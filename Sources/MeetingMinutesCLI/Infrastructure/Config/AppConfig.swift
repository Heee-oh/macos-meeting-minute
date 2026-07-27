import Foundation
import MeetingMinutesIPC

struct AppConfig {
    struct Gemini {
        let apiKey: String
        let model: String
        let fallbackModels: [String]
        let promptURL: URL
        let requestTimeoutSeconds: TimeInterval
        let fileProcessingTimeoutSeconds: TimeInterval
    }

    struct Notion {
        let apiKey: String
        let dataSourceID: String?
        let databaseID: String?
        let titleProperty: String
        let sourceHashProperty: String
        let additionalProperties: [NotionAdditionalProperty]
        let apiVersion: String
        let requestTimeoutSeconds: TimeInterval
    }

    struct Paths {
        let inbox: URL
        let state: URL
        let log: URL

        var processing: URL { inbox.appendingPathComponent(".processing", isDirectory: true) }
        var completed: URL { inbox.appendingPathComponent("completed", isDirectory: true) }
        var failed: URL { inbox.appendingPathComponent("failed", isDirectory: true) }
    }

    struct Processing {
        let stabilityIntervalSeconds: TimeInterval
        let stabilitySampleCount: Int
        let stabilityTimeoutSeconds: TimeInterval
        let maxRetryAttempts: Int
        let retryBaseDelaySeconds: TimeInterval
    }

    struct Collector {
        let voiceMemosStorage: URL
        let voiceMemosMetadataRoot: URL
        let voiceMemosFolderName: String?
    }

    let gemini: Gemini
    let notion: Notion
    let paths: Paths
    let processing: Processing
    let collector: Collector
}

struct FileConfig: Decodable {
    struct Gemini: Decodable {
        var apiKey: String?
        var model: String?
        var fallbackModels: [String]?
        var promptPath: String?
        var requestTimeoutSeconds: TimeInterval?
        var fileProcessingTimeoutSeconds: TimeInterval?
    }

    struct Notion: Decodable {
        var apiKey: String?
        var dataSourceID: String?
        var databaseID: String?
        var titleProperty: String?
        var sourceHashProperty: String?
        var additionalProperties: [NotionAdditionalProperty]?
        var apiVersion: String?
        var requestTimeoutSeconds: TimeInterval?
    }

    struct Paths: Decodable {
        var inbox: String?
        var state: String?
        var log: String?
    }

    struct Processing: Decodable {
        var stabilityIntervalSeconds: TimeInterval?
        var stabilitySampleCount: Int?
        var stabilityTimeoutSeconds: TimeInterval?
        var maxRetryAttempts: Int?
        var retryBaseDelaySeconds: TimeInterval?
    }

    struct Collector: Decodable {
        var voiceMemosPath: String?
        var voiceMemosMetadataPath: String?
        var voiceMemosFolderName: String?
    }

    var gemini: Gemini?
    var notion: Notion?
    var paths: Paths?
    var processing: Processing?
    var collector: Collector?
}
