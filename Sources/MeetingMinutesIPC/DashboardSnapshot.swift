import Foundation

public enum ActivityStage: String, Codable, CaseIterable, Sendable {
    case collectionPending
    case queued
    case geminiProcessing
    case notionRegistration
    case completed
    case skipped
    case failed

    public var progressStep: Int {
        switch self {
        case .collectionPending: return 1
        case .queued: return 2
        case .geminiProcessing: return 3
        case .notionRegistration: return 4
        case .completed, .skipped, .failed: return 5
        }
    }
}

public enum ActivitySource: String, Codable, Sendable {
    case voiceMemo
    case manual
}

public struct ActivitySnapshot: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let source: ActivitySource
    public let stage: ActivityStage
    public let createdAt: Date
    public let updatedAt: Date
    public let notionURL: String?
    public let retryHash: String?
    public let errorMessage: String?
    public let retryable: Bool

    public init(
        id: String,
        title: String,
        source: ActivitySource,
        stage: ActivityStage,
        createdAt: Date,
        updatedAt: Date,
        notionURL: String? = nil,
        retryHash: String? = nil,
        errorMessage: String? = nil,
        retryable: Bool = false
    ) {
        self.id = id
        self.title = title
        self.source = source
        self.stage = stage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.notionURL = notionURL
        self.retryHash = retryHash
        self.errorMessage = errorMessage
        self.retryable = retryable
    }
}

public struct DashboardSnapshot: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let generatedAt: Date
    public let collectorInitializedAt: Date?
    public let collectorUpdatedAt: Date?
    public let collectorFolderName: String?
    public let activities: [ActivitySnapshot]

    public init(
        schemaVersion: Int = 1,
        generatedAt: Date,
        collectorInitializedAt: Date?,
        collectorUpdatedAt: Date?,
        collectorFolderName: String? = nil,
        activities: [ActivitySnapshot]
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.collectorInitializedAt = collectorInitializedAt
        self.collectorUpdatedAt = collectorUpdatedAt
        self.collectorFolderName = collectorFolderName
        self.activities = activities
    }

    public var inProgressCount: Int {
        activities.filter {
            ![ActivityStage.completed, .skipped, .failed].contains($0.stage)
        }.count
    }

    public var completedCount: Int {
        activities.filter { $0.stage == .completed }.count
    }

    public var skippedCount: Int {
        activities.filter { $0.stage == .skipped }.count
    }

    public var failedCount: Int {
        activities.filter { $0.stage == .failed }.count
    }
}
