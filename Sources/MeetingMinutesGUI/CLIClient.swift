import Foundation
import MeetingMinutesIPC

enum GUIClientError: LocalizedError {
    case executableNotFound
    case commandFailed(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .executableNotFound:
            return "설치된 meeting-minutes 실행 파일을 찾을 수 없습니다."
        case .commandFailed(let message):
            return message.isEmpty ? "회의록 명령 실행에 실패했습니다." : message
        case .invalidResponse:
            return "회의록 상태 응답을 읽을 수 없습니다."
        }
    }
}

struct AppLocations: Sendable {
    let executableURL: URL
    let configURL: URL

    static func resolve(fileManager: FileManager = .default) -> AppLocations {
        let applicationSupport = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("MeetingMinutes", isDirectory: true)
        let installed = applicationSupport
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("meeting-minutes")
        let sibling = URL(fileURLWithPath: CommandLine.arguments[0])
            .standardizedFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("meeting-minutes")
        let environmentPath = ProcessInfo.processInfo.environment["MEETING_MINUTES_EXECUTABLE"]
            .map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }

        let executable: URL
        if let environmentPath, fileManager.isExecutableFile(atPath: environmentPath.path) {
            executable = environmentPath
        } else if fileManager.isExecutableFile(atPath: installed.path) {
            executable = installed
        } else {
            executable = sibling
        }
        return AppLocations(
            executableURL: executable,
            configURL: applicationSupport.appendingPathComponent("config.json")
        )
    }
}

struct MeetingMinutesCLIClient: Sendable {
    let locations: AppLocations

    init(locations: AppLocations = .resolve()) {
        self.locations = locations
    }

    func dashboard(limit: Int = 500) async throws -> DashboardSnapshot {
        let data = try await run([
            "status", "--json", "--limit", String(limit),
            "--config", locations.configURL.path
        ])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(DashboardSnapshot.self, from: data)
        } catch {
            throw GUIClientError.invalidResponse
        }
    }

    func collectNow() async throws {
        _ = try await run(["collect", "--config", locations.configURL.path])
    }

    func retry(hash: String) async throws {
        _ = try await run([
            "retry", "--hash", hash,
            "--config", locations.configURL.path
        ])
    }

    private func run(_ arguments: [String]) async throws -> Data {
        let executableURL = locations.executableURL
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw GUIClientError.executableNotFound
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let output = Pipe()
                let errors = Pipe()
                process.executableURL = executableURL
                process.arguments = arguments
                process.standardOutput = output
                process.standardError = errors

                do {
                    try process.run()
                    let outputData = output.fileHandleForReading.readDataToEndOfFile()
                    let errorData = errors.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else {
                        let message = String(data: errorData, encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        throw GUIClientError.commandFailed(message)
                    }
                    continuation.resume(returning: outputData)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
