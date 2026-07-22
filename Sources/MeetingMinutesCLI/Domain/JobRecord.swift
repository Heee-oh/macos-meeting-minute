import Foundation

enum JobStage: String, Codable {
    case claimed
    case geminiResultSaved
    case notionCompleted
    case completed
    case skipped
    case failed

    var isTerminal: Bool {
        self == .completed || self == .skipped
    }
}

enum FailureStage: String, Codable {
    case fileValidation
    case gemini
    case notion
    case archive
}

struct JobFailure: Codable, Equatable {
    let stage: FailureStage
    let message: String
    let retryable: Bool
    let occurredAt: Date
}

struct JobRecord: Codable, Equatable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let contentHash: String
    let originalName: String
    var currentPath: String
    let fileSize: Int64
    let sourceModificationDate: Date
    var stage: JobStage
    var promptHash: String
    var geminiModel: String
    var geminiFileName: String?
    var resultChecksum: String?
    var notionPageID: String?
    var notionPageURL: String?
    var attempts: [String: Int]
    var lastError: JobFailure?
    let createdAt: Date
    var updatedAt: Date

    init(
        contentHash: String,
        originalName: String,
        currentPath: String,
        fileSize: Int64,
        sourceModificationDate: Date,
        promptHash: String,
        geminiModel: String,
        now: Date = Date()
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.contentHash = contentHash
        self.originalName = originalName
        self.currentPath = currentPath
        self.fileSize = fileSize
        self.sourceModificationDate = sourceModificationDate
        self.stage = .claimed
        self.promptHash = promptHash
        self.geminiModel = geminiModel
        self.attempts = [:]
        self.createdAt = now
        self.updatedAt = now
    }
}

struct StoredMeetingResult: Codable, Equatable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let contentHash: String
    let promptHash: String
    let model: String
    let generatedAt: Date
    let minutes: MeetingMinutes

    init(
        contentHash: String,
        promptHash: String,
        model: String,
        minutes: MeetingMinutes,
        generatedAt: Date = Date()
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.contentHash = contentHash
        self.promptHash = promptHash
        self.model = model
        self.generatedAt = generatedAt
        self.minutes = minutes
    }
}
