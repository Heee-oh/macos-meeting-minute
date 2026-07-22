import Foundation

protocol FileSnapshotProviding {
    func snapshot(for url: URL) throws -> FileSnapshot
}

protocol VoiceMemoScanning: FileSnapshotProviding {
    func scan() throws -> [VoiceMemoCandidate]
    func baselineScan() throws -> [VoiceMemoCandidate]
}

extension VoiceMemoScanning {
    func baselineScan() throws -> [VoiceMemoCandidate] {
        try scan()
    }
}

struct VoiceMemoScanner: VoiceMemoScanning {
    private let storageURL: URL
    private let fileManager: FileManager

    init(storageURL: URL, fileManager: FileManager = .default) {
        self.storageURL = storageURL.standardizedFileURL.resolvingSymlinksInPath()
        self.fileManager = fileManager
    }

    func scan() throws -> [VoiceMemoCandidate] {
        do {
            let rootValues = try storageURL.resourceValues(forKeys: [
                .isDirectoryKey,
                .isSymbolicLinkKey
            ])
            guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
                throw CollectorError.storageUnavailable
            }
        } catch let error as CollectorError {
            throw error
        } catch {
            throw mapStorageError(error)
        }

        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        var enumerationError: Error?
        guard let enumerator = fileManager.enumerator(
            at: storageURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, error in
                enumerationError = error
                return false
            }
        ) else {
            throw CollectorError.storageUnavailable
        }

        var candidates: [VoiceMemoCandidate] = []
        for case let url as URL in enumerator {
            guard url.pathExtension.lowercased() == "m4a" else { continue }
            do {
                let values = try url.resourceValues(forKeys: keys)
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      let fileSize = values.fileSize,
                      let modificationDate = values.contentModificationDate else {
                    continue
                }
                let candidateURL = url.standardizedFileURL.resolvingSymlinksInPath()
                guard let relativePath = relativePath(for: candidateURL) else {
                    continue
                }
                let identifier = try fileIdentifier(for: candidateURL)
                candidates.append(
                    VoiceMemoCandidate(
                        relativePath: relativePath,
                        url: candidateURL,
                        fileIdentifier: identifier,
                        snapshot: FileSnapshot(
                            size: Int64(fileSize),
                            modificationDate: modificationDate
                        )
                    )
                )
            } catch where FileSystemErrorClassifier.isMissingFile(error) {
                continue
            } catch {
                throw mapStorageError(error)
            }
        }

        if let enumerationError {
            throw mapStorageError(enumerationError)
        }
        return candidates.sorted { $0.relativePath < $1.relativePath }
    }

    func snapshot(for url: URL) throws -> FileSnapshot {
        do {
            let values = try url.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
                .contentModificationDateKey
            ])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let fileSize = values.fileSize,
                  let modificationDate = values.contentModificationDate else {
                throw CollectorError.recordingNotReady
            }
            return FileSnapshot(
                size: Int64(fileSize),
                modificationDate: modificationDate
            )
        } catch let error as CollectorError {
            throw error
        } catch where FileSystemErrorClassifier.isMissingFile(error) {
            throw CollectorError.recordingNotReady
        } catch {
            throw mapStorageError(error)
        }
    }

    private func relativePath(for url: URL) -> String? {
        let rootPath = storageURL.path.hasSuffix("/")
            ? storageURL.path
            : storageURL.path + "/"
        guard url.path.hasPrefix(rootPath) else { return nil }
        return String(url.path.dropFirst(rootPath.count))
    }

    private func fileIdentifier(for url: URL) throws -> String {
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        guard let system = attributes[.systemNumber] as? NSNumber,
              let file = attributes[.systemFileNumber] as? NSNumber else {
            throw CollectorError.storageUnavailable
        }
        let creationDate = attributes[.creationDate] as? Date
        let creationBits = creationDate?.timeIntervalSince1970.bitPattern ?? 0
        return "\(system.uint64Value):\(file.uint64Value):\(creationBits)"
    }

    private func mapStorageError(_ error: Error) -> CollectorError {
        FileSystemErrorClassifier.isPermissionDenied(error)
            ? .storagePermissionDenied
            : .storageUnavailable
    }
}
