import Foundation

final class FileLogger {
    enum Level: String {
        case info = "INFO"
        case warning = "WARN"
        case error = "ERROR"
    }

    private let url: URL
    private let lock = NSLock()
    private let formatter = ISO8601DateFormatter()

    init(url: URL, fileManager: FileManager = .default) throws {
        self.url = url
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        if !fileManager.fileExists(atPath: url.path) {
            guard fileManager.createFile(
                atPath: url.path,
                contents: nil,
                attributes: [.posixPermissions: 0o600]
            ) else {
                throw ProcessingError.invalidConfiguration("로그 파일을 생성할 수 없습니다.")
            }
        }
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func log(_ level: Level, _ message: String) {
        let safeMessage = message.replacingOccurrences(of: "\n", with: " ")
        let line = "\(formatter.string(from: Date())) [\(level.rawValue)] \(safeMessage)\n"
        guard let data = line.data(using: .utf8) else { return }

        lock.lock()
        defer { lock.unlock() }
        do {
            let handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            // Logging must never change the processing result.
        }
    }
}
