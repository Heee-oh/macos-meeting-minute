import Foundation

enum Command {
    case process(files: [URL], configPath: String?)
    case retryHash(String, configPath: String?)
    case retryFailed(configPath: String?)
    case collect(configPath: String?)
    case status(limit: Int, configPath: String?)
    case diagnoseVoiceMemos(storageURL: URL?)
    case help

    var configPath: String? {
        switch self {
        case .process(_, let configPath),
             .retryHash(_, let configPath),
             .retryFailed(let configPath),
             .collect(let configPath),
             .status(_, let configPath):
            return configPath
        case .diagnoseVoiceMemos, .help:
            return nil
        }
    }
}

struct CommandLineParser {
    func parse(arguments: [String]) throws -> Command {
        var arguments = arguments
        guard !arguments.isEmpty else {
            throw ProcessingError.invalidArguments(Self.usage)
        }

        let command = arguments.removeFirst()
        let configPath = try extractOption("--config", from: &arguments)

        switch command {
        case "diagnose-voice-memos":
            guard configPath == nil else {
                throw ProcessingError.invalidArguments(Self.usage)
            }
            let storagePath = try extractOption("--storage", from: &arguments)
            guard arguments == ["--schema-only"] else {
                throw ProcessingError.invalidArguments(Self.usage)
            }
            let storageURL = storagePath.map {
                URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)
                    .standardizedFileURL
            }
            return .diagnoseVoiceMemos(storageURL: storageURL)
        case "status":
            let limitValue = try extractOption("--limit", from: &arguments)
            guard arguments == ["--json"] else {
                throw ProcessingError.invalidArguments(Self.usage)
            }
            let limit: Int
            if let limitValue {
                guard let parsed = Int(limitValue), (1...1_000).contains(parsed) else {
                    throw ProcessingError.invalidArguments("--limit은 1~1000이어야 합니다.")
                }
                limit = parsed
            } else {
                limit = 200
            }
            return .status(limit: limit, configPath: configPath)
        case "collect":
            guard arguments.isEmpty else {
                throw ProcessingError.invalidArguments(Self.usage)
            }
            return .collect(configPath: configPath)
        case "process":
            guard !arguments.isEmpty, arguments.allSatisfy({ !$0.hasPrefix("--") }) else {
                throw ProcessingError.invalidArguments(Self.usage)
            }
            return .process(
                files: arguments.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) },
                configPath: configPath
            )
        case "retry":
            if arguments == ["--failed"] {
                return .retryFailed(configPath: configPath)
            }
            guard arguments.count == 2,
                  arguments[0] == "--hash",
                  isSHA256(arguments[1]) else {
                throw ProcessingError.invalidArguments(Self.usage)
            }
            return .retryHash(arguments[1].lowercased(), configPath: configPath)
        case "help", "--help", "-h":
            return .help
        default:
            throw ProcessingError.invalidArguments(Self.usage)
        }
    }

    private func extractOption(_ name: String, from arguments: inout [String]) throws -> String? {
        guard let index = arguments.firstIndex(of: name) else { return nil }
        let valueIndex = arguments.index(after: index)
        guard valueIndex < arguments.endIndex else {
            throw ProcessingError.invalidArguments("\(name) 뒤에 값이 필요합니다.")
        }
        let value = arguments[valueIndex]
        arguments.remove(at: valueIndex)
        arguments.remove(at: index)
        return value
    }

    private func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy(\.isHexDigit)
    }

    static let usage = """
    사용법:
      meeting-minutes process [--config <path>] <audio-file> [audio-file ...]
      meeting-minutes collect [--config <path>]
      meeting-minutes status --json [--limit <1...1000>] [--config <path>]
      meeting-minutes diagnose-voice-memos --schema-only [--storage <path>]
      meeting-minutes retry [--config <path>] --hash <sha256>
      meeting-minutes retry [--config <path>] --failed
    """
}
