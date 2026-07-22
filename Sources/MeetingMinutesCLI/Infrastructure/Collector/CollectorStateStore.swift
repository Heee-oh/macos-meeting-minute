import Foundation

struct CollectorStateStore {
    private let root: URL
    private let collectorDirectory: URL
    private let stateURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(root: URL, fileManager: FileManager = .default) {
        self.root = root
        self.collectorDirectory = root.appendingPathComponent("collector", isDirectory: true)
        self.stateURL = collectorDirectory.appendingPathComponent("state.json")
        self.fileManager = fileManager

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        self.decoder = decoder
    }

    var lockURL: URL { root.appendingPathComponent("collector.lock") }

    func prepareDirectories() throws {
        do {
            try createPrivateDirectory(root)
            try createPrivateDirectory(collectorDirectory)
        } catch {
            throw CollectorError.stateUnavailable
        }
    }

    func load() throws -> CollectorState? {
        guard fileManager.fileExists(atPath: stateURL.path) else { return nil }
        do {
            let values = try stateURL.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey
            ])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw CollectorError.stateUnavailable
            }
            let state = try decoder.decode(
                CollectorState.self,
                from: Data(contentsOf: stateURL)
            )
            guard state.schemaVersion == CollectorState.currentSchemaVersion else {
                throw CollectorError.stateUnavailable
            }
            return state
        } catch let error as CollectorError {
            throw error
        } catch {
            throw CollectorError.stateUnavailable
        }
    }

    func save(_ state: CollectorState) throws {
        do {
            try createPrivateDirectory(collectorDirectory)
            let data = try encoder.encode(state)
            try data.write(to: stateURL, options: .atomic)
            try fileManager.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: stateURL.path
            )
        } catch {
            throw CollectorError.stateUnavailable
        }
    }

    private func createPrivateDirectory(_ url: URL) throws {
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
            throw CollectorError.stateUnavailable
        }
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
}
