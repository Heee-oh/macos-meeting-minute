import Foundation

protocol OpenFileChecking {
    func isOpen(_ url: URL) throws -> Bool
}

struct LsofOpenFileChecker: OpenFileChecking {
    private let executableURL: URL

    init(executableURL: URL = URL(fileURLWithPath: "/usr/sbin/lsof")) {
        self.executableURL = executableURL
    }

    func isOpen(_ url: URL) throws -> Bool {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["-t", "--", url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            throw CollectorError.openFileCheckFailed
        }

        switch process.terminationStatus {
        case 0:
            return true
        case 1:
            return false
        default:
            throw CollectorError.openFileCheckFailed
        }
    }
}
