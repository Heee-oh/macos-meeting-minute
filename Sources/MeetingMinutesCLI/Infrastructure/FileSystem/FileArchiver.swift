import Foundation

struct FileArchiver {
    private let paths: AppConfig.Paths
    private let fileManager: FileManager

    init(paths: AppConfig.Paths, fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
    }

    func prepareDirectories() throws {
        try createDirectory(paths.inbox, permissions: 0o700)
        try createDirectory(paths.processing, permissions: 0o700)
        try createDirectory(paths.completed, permissions: 0o700)
        try createDirectory(paths.failed, permissions: 0o700)
    }

    func validateInboxFile(_ url: URL) throws {
        let source = url.standardizedFileURL.resolvingSymlinksInPath()
        let inbox = paths.inbox.standardizedFileURL.resolvingSymlinksInPath()

        guard source.deletingLastPathComponent() == inbox else {
            throw ProcessingError.invalidFile(
                "감시 폴더의 바로 아래에 있는 파일만 처리할 수 있습니다."
            )
        }
    }

    func claim(_ source: URL, contentHash: String) throws -> URL {
        let preferredName = "\(contentHash.prefix(12))-\(source.lastPathComponent)"
        return try move(source, into: paths.processing, preferredName: preferredName)
    }

    func moveToCompleted(_ source: URL, originalName: String) throws -> URL {
        try move(source, into: paths.completed, preferredName: originalName)
    }

    func moveToFailed(_ source: URL, originalName: String) throws -> URL {
        try move(source, into: paths.failed, preferredName: originalName)
    }

    private func move(_ source: URL, into directory: URL, preferredName: String) throws -> URL {
        guard fileManager.fileExists(atPath: source.path) else {
            throw ProcessingError.invalidFile("이동할 파일을 찾을 수 없습니다.")
        }

        let destination = uniqueDestination(in: directory, preferredName: preferredName)
        do {
            try fileManager.moveItem(at: source, to: destination)
            return destination
        } catch {
            throw ProcessingError.invalidFile("파일을 이동하지 못했습니다.")
        }
    }

    private func uniqueDestination(in directory: URL, preferredName: String) -> URL {
        let preferred = directory.appendingPathComponent(preferredName)
        guard fileManager.fileExists(atPath: preferred.path) else { return preferred }

        let name = (preferredName as NSString).deletingPathExtension
        let fileExtension = (preferredName as NSString).pathExtension
        var index = 2

        while true {
            let candidateName = fileExtension.isEmpty
                ? "\(name)-\(index)"
                : "\(name)-\(index).\(fileExtension)"
            let candidate = directory.appendingPathComponent(candidateName)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
        }
    }

    private func createDirectory(_ url: URL, permissions: Int) throws {
        try fileManager.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: permissions]
        )
        try? fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }
}
