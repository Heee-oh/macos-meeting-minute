import Foundation

public enum NotionPropertyValueSource: String, Codable, CaseIterable, Sendable {
    case createdTime
    case recordingDate
    case sourceFileName

    public var notionType: String {
        switch self {
        case .createdTime:
            return "created_time"
        case .recordingDate:
            return "date"
        case .sourceFileName:
            return "rich_text"
        }
    }
}

public struct NotionAdditionalProperty: Codable, Equatable, Hashable, Sendable {
    public let name: String
    public let valueSource: NotionPropertyValueSource

    public init(name: String, valueSource: NotionPropertyValueSource) {
        self.name = name
        self.valueSource = valueSource
    }
}
