import Foundation

enum CollectionStatus: String, Codable {
    case baseline
    case pending
    case imported
}

struct CollectedRecording: Codable, Equatable {
    let relativePath: String
    var displayName: String? = nil
    var fileIdentifier: String
    var status: CollectionStatus
    var lastSize: Int64
    var lastModificationDate: Date
    var stableObservationCount: Int
    let destinationFileName: String
    let firstSeenAt: Date
    var lastSeenAt: Date
    var importedAt: Date?
}

struct CollectorState: Codable, Equatable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let initializedAt: Date
    var updatedAt: Date
    var recordings: [String: CollectedRecording]

    init(
        initializedAt: Date = Date(),
        recordings: [String: CollectedRecording] = [:]
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.initializedAt = initializedAt
        self.updatedAt = initializedAt
        self.recordings = recordings
    }
}

struct VoiceMemoCandidate: Equatable {
    let relativePath: String
    var displayName: String? = nil
    let url: URL
    let fileIdentifier: String
    let snapshot: FileSnapshot
}

enum CollectorError: LocalizedError {
    case storageUnavailable
    case storagePermissionDenied
    case stateUnavailable
    case inboxUnavailable
    case inboxPermissionDenied
    case openFileCheckFailed
    case recordingNotReady
    case destinationConflict
    case copyFailed

    var errorDescription: String? {
        switch self {
        case .storageUnavailable:
            return "음성 메모 저장소를 찾을 수 없습니다."
        case .storagePermissionDenied:
            return "음성 메모 저장소 접근 권한이 없습니다. Full Disk Access를 확인하세요."
        case .stateUnavailable:
            return "음성 메모 수집 이력을 읽거나 저장할 수 없습니다."
        case .inboxUnavailable:
            return "음성 메모를 복사할 inbox 경로를 사용할 수 없습니다."
        case .inboxPermissionDenied:
            return "inbox 또는 임시 복사 폴더에 쓸 권한이 없습니다."
        case .openFileCheckFailed:
            return "음성 파일 사용 여부를 확인할 수 없습니다."
        case .recordingNotReady:
            return "음성 파일이 아직 수집 가능한 상태가 아닙니다."
        case .destinationConflict:
            return "inbox에 충돌하는 수집 파일이 있습니다."
        case .copyFailed:
            return "음성 메모를 inbox로 복사하지 못했습니다."
        }
    }

    var shouldNotify: Bool {
        switch self {
        case .recordingNotReady:
            return false
        default:
            return true
        }
    }
}
