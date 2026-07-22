import Foundation

struct FolderScopedVoiceMemoScanner: VoiceMemoScanning {
    private let base: VoiceMemoScanning
    private let metadata: VoiceMemoFolderMetadataProviding
    private let folderName: String

    init(
        base: VoiceMemoScanning,
        metadata: VoiceMemoFolderMetadataProviding,
        folderName: String
    ) {
        self.base = base
        self.metadata = metadata
        self.folderName = folderName
    }

    func scan() throws -> [VoiceMemoCandidate] {
        let members = try metadata.members(inFolderNamed: folderName)
        let membersByIdentifier = Dictionary(
            members.map { (normalizedIdentifier($0.recordingIdentifier), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return try base.scan().compactMap { candidate in
            let identifier = normalizedIdentifier(candidate.relativePath)
            guard let member = membersByIdentifier[identifier] else { return nil }
            return VoiceMemoCandidate(
                relativePath: candidate.relativePath,
                displayName: member.displayName,
                url: candidate.url,
                fileIdentifier: candidate.fileIdentifier,
                snapshot: candidate.snapshot
            )
        }
    }

    func baselineScan() throws -> [VoiceMemoCandidate] {
        try base.baselineScan()
    }

    func snapshot(for url: URL) throws -> FileSnapshot {
        try base.snapshot(for: url)
    }

    private func normalizedIdentifier(_ value: String) -> String {
        let path = value.removingPercentEncoding ?? value
        return URL(fileURLWithPath: path)
            .deletingPathExtension()
            .lastPathComponent
            .lowercased()
    }
}
