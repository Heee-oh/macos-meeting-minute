import Foundation

protocol NotificationService {
    func notify(title: String, message: String) throws
}

struct MacNotifier: NotificationService {
    func notify(title: String, message: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e", "on run argv",
            "-e", "«event sysonotf» (item 1 of argv) given «class appr»:(item 2 of argv)",
            "-e", "end run",
            "--",
            message,
            title
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw ProcessingError.notificationFailed
            }
        } catch {
            throw ProcessingError.notificationFailed
        }
    }
}
