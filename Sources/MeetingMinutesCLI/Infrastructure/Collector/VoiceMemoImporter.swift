import Foundation

protocol RecordingImporting {
    func importRecording(
        _ candidate: VoiceMemoCandidate,
        destinationFileName: String
    ) async throws -> URL

    func finalizeImport(destinationFileName: String) throws
}

extension RecordingImporting {
    func finalizeImport(destinationFileName: String) throws {}
}

struct VoiceMemoImporter: RecordingImporting {
    private let inbox: URL
    private let incoming: URL
    private let openFileChecker: OpenFileChecking
    private let playabilityChecker: AudioPlayabilityChecking
    private let snapshotProvider: FileSnapshotProviding
    private let fileManager: FileManager
    private let hasher = SHA256Hasher()

    init(
        inbox: URL,
        openFileChecker: OpenFileChecking,
        playabilityChecker: AudioPlayabilityChecking,
        snapshotProvider: FileSnapshotProviding,
        fileManager: FileManager = .default
    ) {
        let canonicalInbox = inbox.standardizedFileURL.resolvingSymlinksInPath()
        self.inbox = canonicalInbox
        self.incoming = canonicalInbox
            .appendingPathComponent(".incoming", isDirectory: true)
            .standardizedFileURL
        self.openFileChecker = openFileChecker
        self.playabilityChecker = playabilityChecker
        self.snapshotProvider = snapshotProvider
        self.fileManager = fileManager
    }

    func importRecording(
        _ candidate: VoiceMemoCandidate,
        destinationFileName: String
    ) async throws -> URL {
        guard destinationFileName == URL(fileURLWithPath: destinationFileName).lastPathComponent,
              destinationFileName.lowercased().hasSuffix(".m4a") else {
            throw CollectorError.destinationConflict
        }
        try prepareDirectories()

        let finalURL = inbox.appendingPathComponent(destinationFileName)
        let stagingURL = incoming.appendingPathComponent(destinationFileName + ".partial")
        let receiptURL = incoming.appendingPathComponent(destinationFileName + ".receipt")

        try await validateSource(candidate)
        if fileManager.fileExists(atPath: finalURL.path) {
            guard try await matchesImportedCopy(finalURL, candidate: candidate) else {
                throw CollectorError.destinationConflict
            }
            return finalURL
        }

        if fileManager.fileExists(atPath: receiptURL.path) {
            guard try loadReceipt(at: receiptURL).matches(
                candidate,
                destinationFileName: destinationFileName
            ) else {
                throw CollectorError.destinationConflict
            }

            if !fileManager.fileExists(atPath: stagingURL.path) {
                // The verified staging file was already published and then claimed by
                // Folder Action before collector state could be committed.
                return finalURL
            }
            guard try await matchesStagedCopy(stagingURL, candidate: candidate) else {
                throw CollectorError.destinationConflict
            }
            return try await publishStaging(
                stagingURL,
                to: finalURL,
                candidate: candidate
            )
        }

        do {
            if fileManager.fileExists(atPath: stagingURL.path) {
                try fileManager.removeItem(at: stagingURL)
            }
            try fileManager.copyItem(at: candidate.url, to: stagingURL)
            try fileManager.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: stagingURL.path
            )

            let stagedSnapshot = try localSnapshot(for: stagingURL)
            guard stagedSnapshot.size == candidate.snapshot.size else {
                throw CollectorError.copyFailed
            }
            try await playabilityChecker.validate(stagingURL)

            guard try snapshotProvider.snapshot(for: candidate.url) == candidate.snapshot,
                  try !openFileChecker.isOpen(candidate.url) else {
                throw CollectorError.recordingNotReady
            }

            try saveReceipt(
                ImportReceipt(candidate: candidate, destinationFileName: destinationFileName),
                to: receiptURL
            )
            return try await publishStaging(
                stagingURL,
                to: finalURL,
                candidate: candidate
            )
        } catch let error as CollectorError {
            try? fileManager.removeItem(at: stagingURL)
            try? fileManager.removeItem(at: receiptURL)
            throw error
        } catch {
            try? fileManager.removeItem(at: stagingURL)
            try? fileManager.removeItem(at: receiptURL)
            throw mapImportError(error, sourceURL: candidate.url)
        }
    }

    func finalizeImport(destinationFileName: String) throws {
        let stagingURL = incoming.appendingPathComponent(destinationFileName + ".partial")
        let receiptURL = incoming.appendingPathComponent(destinationFileName + ".receipt")
        do {
            if fileManager.fileExists(atPath: stagingURL.path) {
                try fileManager.removeItem(at: stagingURL)
            }
            if fileManager.fileExists(atPath: receiptURL.path) {
                try fileManager.removeItem(at: receiptURL)
            }
        } catch {
            throw mapInboxError(error)
        }
    }

    private func validateSource(_ candidate: VoiceMemoCandidate) async throws {
        guard candidate.snapshot.size > 0,
              try snapshotProvider.snapshot(for: candidate.url) == candidate.snapshot,
              try !openFileChecker.isOpen(candidate.url) else {
            throw CollectorError.recordingNotReady
        }
        try await playabilityChecker.validate(candidate.url)
    }

    private func matchesImportedCopy(
        _ destination: URL,
        candidate: VoiceMemoCandidate
    ) async throws -> Bool {
        let destinationSnapshot: FileSnapshot
        do {
            destinationSnapshot = try localSnapshot(for: destination)
        } catch {
            throw mapInboxError(error)
        }
        guard destinationSnapshot.size == candidate.snapshot.size else { return false }

        do {
            let sourceHash = try hasher.hash(fileAt: candidate.url)
            let destinationHash = try hasher.hash(fileAt: destination)
            guard sourceHash == destinationHash else { return false }
            try await playabilityChecker.validate(destination)
            guard try snapshotProvider.snapshot(for: candidate.url) == candidate.snapshot,
                  try !openFileChecker.isOpen(candidate.url) else {
                throw CollectorError.recordingNotReady
            }
            return true
        } catch let error as CollectorError {
            throw error
        } catch {
            let mapped = mapImportError(error, sourceURL: candidate.url)
            switch mapped {
            case .storagePermissionDenied, .inboxPermissionDenied:
                throw mapped
            default:
                return false
            }
        }
    }

    private func matchesStagedCopy(
        _ stagingURL: URL,
        candidate: VoiceMemoCandidate
    ) async throws -> Bool {
        let stagedSnapshot = try localSnapshot(for: stagingURL)
        guard stagedSnapshot.size == candidate.snapshot.size else { return false }
        do {
            guard try hasher.hash(fileAt: candidate.url) == hasher.hash(fileAt: stagingURL) else {
                return false
            }
            try await playabilityChecker.validate(stagingURL)
            guard try snapshotProvider.snapshot(for: candidate.url) == candidate.snapshot,
                  try !openFileChecker.isOpen(candidate.url) else {
                throw CollectorError.recordingNotReady
            }
            return true
        } catch let error as CollectorError {
            throw error
        } catch {
            let mapped = mapImportError(error, sourceURL: candidate.url)
            switch mapped {
            case .storagePermissionDenied, .inboxPermissionDenied:
                throw mapped
            default:
                return false
            }
        }
    }

    private func publishStaging(
        _ stagingURL: URL,
        to finalURL: URL,
        candidate: VoiceMemoCandidate
    ) async throws -> URL {
        do {
            try fileManager.moveItem(at: stagingURL, to: finalURL)
            return finalURL
        } catch {
            if fileManager.fileExists(atPath: finalURL.path),
               try await matchesImportedCopy(finalURL, candidate: candidate) {
                try? fileManager.removeItem(at: stagingURL)
                return finalURL
            }
            throw mapInboxError(error)
        }
    }

    private func saveReceipt(_ receipt: ImportReceipt, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            try encoder.encode(receipt).write(to: url, options: .atomic)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            throw mapInboxError(error)
        }
    }

    private func loadReceipt(at url: URL) throws -> ImportReceipt {
        do {
            let values = try url.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey
            ])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw CollectorError.destinationConflict
            }
            return try JSONDecoder().decode(ImportReceipt.self, from: Data(contentsOf: url))
        } catch let error as CollectorError {
            throw error
        } catch {
            throw mapInboxError(error)
        }
    }

    private func localSnapshot(for url: URL) throws -> FileSnapshot {
        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .contentModificationDateKey
        ])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let fileSize = values.fileSize,
              let modificationDate = values.contentModificationDate else {
            throw CollectorError.copyFailed
        }
        return FileSnapshot(
            size: Int64(fileSize),
            modificationDate: modificationDate
        )
    }

    private func prepareDirectories() throws {
        do {
            try createDirectory(inbox)
            try createDirectory(incoming)
        } catch let error as CollectorError {
            throw error
        } catch {
            throw mapInboxError(error)
        }
    }

    private func createDirectory(_ url: URL) throws {
        try fileManager.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let values = try url.resourceValues(forKeys: [
            .isDirectoryKey,
            .isSymbolicLinkKey
        ])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw CollectorError.inboxUnavailable
        }
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private func mapInboxError(_ error: Error) -> CollectorError {
        FileSystemErrorClassifier.isPermissionDenied(error)
            ? .inboxPermissionDenied
            : .copyFailed
    }

    private func mapImportError(_ error: Error, sourceURL: URL) -> CollectorError {
        guard FileSystemErrorClassifier.isPermissionDenied(error) else {
            return .copyFailed
        }
        return fileManager.isReadableFile(atPath: sourceURL.path)
            ? .inboxPermissionDenied
            : .storagePermissionDenied
    }
}

private struct ImportReceipt: Codable {
    let schemaVersion: Int
    let fileIdentifier: String
    let fileSize: Int64
    let modificationDateBits: UInt64
    let destinationFileName: String

    init(candidate: VoiceMemoCandidate, destinationFileName: String) {
        self.schemaVersion = 1
        self.fileIdentifier = candidate.fileIdentifier
        self.fileSize = candidate.snapshot.size
        self.modificationDateBits = candidate.snapshot.modificationDate
            .timeIntervalSince1970
            .bitPattern
        self.destinationFileName = destinationFileName
    }

    func matches(
        _ candidate: VoiceMemoCandidate,
        destinationFileName: String
    ) -> Bool {
        schemaVersion == 1
            && fileIdentifier == candidate.fileIdentifier
            && fileSize == candidate.snapshot.size
            && modificationDateBits == candidate.snapshot.modificationDate
                .timeIntervalSince1970
                .bitPattern
            && self.destinationFileName == destinationFileName
    }
}
