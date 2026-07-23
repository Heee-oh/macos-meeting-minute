import Foundation

protocol FolderActionManaging {
    func reconnect(from oldInbox: URL?, to newInbox: URL) async throws
}

enum FolderActionManagerError: LocalizedError {
    case scriptNotInstalled
    case configurationFailed

    var errorDescription: String? {
        switch self {
        case .scriptNotInstalled:
            return "meeting-minutes.scpt가 설치되지 않아 Folder Action을 연결하지 못했습니다."
        case .configurationFailed:
            return "macOS Folder Action 연결에 실패했습니다. 자동화 권한을 확인하세요."
        }
    }
}

struct FolderActionManager: FolderActionManaging {
    private let scriptURL: URL
    private let fileManager: FileManager

    init(
        scriptURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        self.scriptURL = scriptURL ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Scripts/Folder Action Scripts", isDirectory: true)
            .appendingPathComponent("meeting-minutes.scpt")
    }

    func reconnect(from oldInbox: URL?, to newInbox: URL) async throws {
        guard fileManager.isReadableFile(atPath: scriptURL.path) else {
            throw FolderActionManagerError.scriptNotInstalled
        }
        let oldPath = oldInbox?.standardizedFileURL.path ?? ""
        let newPath = newInbox.standardizedFileURL.path
        let arguments = [
            "-e", Self.appleScript,
            oldPath,
            newPath,
            scriptURL.path,
            scriptURL.lastPathComponent
        ]
        try await runOSAScript(arguments: arguments)
    }

    private func runOSAScript(arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let output = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = arguments
                process.standardOutput = output
                process.standardError = output

                do {
                    try process.run()
                    _ = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else {
                        throw FolderActionManagerError.configurationFailed
                    }
                    continuation.resume()
                } catch let error as FolderActionManagerError {
                    continuation.resume(throwing: error)
                } catch {
                    continuation.resume(
                        throwing: FolderActionManagerError.configurationFailed
                    )
                }
            }
        }
    }

    private static let appleScript = """
    on run argv
        set oldFolderPath to item 1 of argv
        set newFolderPath to item 2 of argv
        set actionScriptPath to item 3 of argv
        set actionScriptName to item 4 of argv

        tell application "System Events"
            set folder actions enabled to true
            set newFolder to folder newFolderPath
            set configuredAction to attach action to newFolder using actionScriptPath
            set enabled of configuredAction to true
            try
                set enabled of every script of configuredAction to true
            end try

            if oldFolderPath is not "" and oldFolderPath is not newFolderPath then
                try
                    set oldFolder to folder oldFolderPath
                    remove action from oldFolder using action name actionScriptName
                end try
            end if
        end tell
    end run
    """
}
