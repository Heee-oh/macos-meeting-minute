import Foundation

enum ProcessingError: LocalizedError {
    case invalidArguments(String)
    case invalidConfiguration(String)
    case invalidFile(String)
    case unsupportedAudioFormat(String)
    case fileNotStable(String)
    case fileChangedDuringHash
    case stateCorrupted(String)
    case invalidGeminiResponse(String)
    case missingCachedResult(String)
    case remoteService(service: String, statusCode: Int?, retryable: Bool)
    case notificationFailed

    var errorDescription: String? {
        switch self {
        case .invalidArguments(let message),
             .invalidConfiguration(let message),
             .invalidFile(let message),
             .unsupportedAudioFormat(let message),
             .fileNotStable(let message),
             .stateCorrupted(let message),
             .invalidGeminiResponse(let message),
             .missingCachedResult(let message):
            return message
        case .fileChangedDuringHash:
            return "해시 계산 중 파일이 변경되었습니다."
        case .remoteService(let service, let statusCode, _):
            if let statusCode {
                return "\(service) API 요청이 실패했습니다. (HTTP \(statusCode))"
            }
            return "\(service) API 네트워크 요청이 실패했습니다."
        case .notificationFailed:
            return "macOS 알림을 표시하지 못했습니다."
        }
    }

    var isRetryable: Bool {
        switch self {
        case .fileNotStable, .fileChangedDuringHash:
            return true
        case .remoteService(_, _, let retryable):
            return retryable
        default:
            return false
        }
    }
}
