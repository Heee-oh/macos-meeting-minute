import Foundation
import MeetingMinutesIPC

enum NotionTargetKind: String, CaseIterable, Identifiable {
    case dataSource
    case database

    var id: Self { self }

    var title: String {
        switch self {
        case .dataSource: return "데이터 소스"
        case .database: return "데이터베이스"
        }
    }
}

struct GUISettingsSnapshot: Equatable {
    let hasGeminiAPIKey: Bool
    let hasNotionAPIKey: Bool
    let notionTargetKind: NotionTargetKind
    let notionTargetID: String
    let titlePropertyName: String
    let sourceHashPropertyName: String
    let additionalProperties: [NotionAdditionalProperty]
    let inboxURL: URL
}

struct GUISettingsUpdate {
    let geminiAPIKeyReplacement: String?
    let notionAPIKeyReplacement: String?
    let notionTargetKind: NotionTargetKind
    let notionTargetID: String
    let titlePropertyName: String
    let sourceHashPropertyName: String
    let additionalProperties: [NotionAdditionalProperty]
    let inboxURL: URL

    init(
        geminiAPIKeyReplacement: String?,
        notionAPIKeyReplacement: String?,
        notionTargetKind: NotionTargetKind,
        notionTargetID: String,
        titlePropertyName: String,
        sourceHashPropertyName: String,
        additionalProperties: [NotionAdditionalProperty] = [],
        inboxURL: URL
    ) {
        self.geminiAPIKeyReplacement = geminiAPIKeyReplacement
        self.notionAPIKeyReplacement = notionAPIKeyReplacement
        self.notionTargetKind = notionTargetKind
        self.notionTargetID = notionTargetID
        self.titlePropertyName = titlePropertyName
        self.sourceHashPropertyName = sourceHashPropertyName
        self.additionalProperties = additionalProperties
        self.inboxURL = inboxURL
    }
}

enum GUISettingsError: LocalizedError {
    case invalidConfiguration
    case missingGeminiAPIKey
    case missingNotionAPIKey
    case invalidNotionTargetID
    case invalidNotionPropertyName
    case invalidInbox
    case configurationWriteFailed

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration:
            return "설정 파일 형식이 올바르지 않습니다."
        case .missingGeminiAPIKey:
            return "Gemini API 키를 입력하세요."
        case .missingNotionAPIKey:
            return "Notion API 토큰을 입력하세요."
        case .invalidNotionTargetID:
            return "Notion 데이터 소스 또는 데이터베이스 ID 형식을 확인하세요."
        case .invalidNotionPropertyName:
            return "Notion 속성 이름은 서로 다른 1~100자여야 합니다."
        case .invalidInbox:
            return "녹음 전용 폴더를 선택하세요. 홈 폴더나 디스크 루트는 사용할 수 없습니다."
        case .configurationWriteFailed:
            return "설정 파일을 안전하게 저장하지 못했습니다."
        }
    }
}

struct GUISettingsStore {
    private let configURL: URL
    private let fileManager: FileManager
    private let homeDirectory: URL

    init(
        configURL: URL,
        fileManager: FileManager = .default,
        homeDirectory: URL? = nil
    ) {
        self.configURL = configURL
        self.fileManager = fileManager
        self.homeDirectory = homeDirectory ?? fileManager.homeDirectoryForCurrentUser
    }

    func load() throws -> GUISettingsSnapshot {
        let document = try loadDocument()
        return try snapshot(from: document)
    }

    func save(_ update: GUISettingsUpdate) throws -> GUISettingsSnapshot {
        var document = try loadDocument()
        var gemini = object(document["gemini"])
        var notion = object(document["notion"])
        var paths = object(document["paths"])

        if let replacement = nonEmpty(update.geminiAPIKeyReplacement) {
            gemini["apiKey"] = replacement
        }
        if let replacement = nonEmpty(update.notionAPIKeyReplacement) {
            notion["apiKey"] = replacement
        }
        guard isConfiguredSecret(gemini["apiKey"] as? String) else {
            throw GUISettingsError.missingGeminiAPIKey
        }
        guard isConfiguredSecret(notion["apiKey"] as? String) else {
            throw GUISettingsError.missingNotionAPIKey
        }

        let notionTargetID = try validatedNotionIdentifier(update.notionTargetID)
        switch update.notionTargetKind {
        case .dataSource:
            notion["dataSourceID"] = notionTargetID
            notion["databaseID"] = NSNull()
        case .database:
            notion["dataSourceID"] = NSNull()
            notion["databaseID"] = notionTargetID
        }
        let propertyNames = try validatedPropertyNames(
            title: update.titlePropertyName,
            sourceHash: update.sourceHashPropertyName
        )
        let additionalProperties = try validatedAdditionalProperties(
            update.additionalProperties,
            reservedNames: [propertyNames.title, propertyNames.sourceHash]
        )
        notion["titleProperty"] = propertyNames.title
        notion["sourceHashProperty"] = propertyNames.sourceHash
        notion["additionalProperties"] = additionalProperties.map {
            [
                "name": $0.name,
                "valueSource": $0.valueSource.rawValue
            ]
        }

        let inboxURL = try validatedInboxURL(update.inboxURL)
        try prepareInbox(at: inboxURL)
        paths["inbox"] = inboxURL.path

        document["gemini"] = gemini
        document["notion"] = notion
        document["paths"] = paths
        try write(document)
        return try snapshot(from: document)
    }

    func notionSchemaConfiguration(
        for update: GUISettingsUpdate
    ) throws -> NotionSchemaConfiguration {
        let document = try loadDocument()
        let gemini = object(document["gemini"])
        let notion = object(document["notion"])
        let geminiAPIKey = nonEmpty(update.geminiAPIKeyReplacement)
            ?? nonEmpty(gemini["apiKey"] as? String)
        guard isConfiguredSecret(geminiAPIKey) else {
            throw GUISettingsError.missingGeminiAPIKey
        }
        let apiKey = nonEmpty(update.notionAPIKeyReplacement)
            ?? nonEmpty(notion["apiKey"] as? String)
        guard isConfiguredSecret(apiKey) else {
            throw GUISettingsError.missingNotionAPIKey
        }
        let propertyNames = try validatedPropertyNames(
            title: update.titlePropertyName,
            sourceHash: update.sourceHashPropertyName
        )
        let additionalProperties = try validatedAdditionalProperties(
            update.additionalProperties,
            reservedNames: [propertyNames.title, propertyNames.sourceHash]
        )
        _ = try validatedInboxURL(update.inboxURL)
        return NotionSchemaConfiguration(
            apiKey: apiKey ?? "",
            targetKind: update.notionTargetKind,
            targetID: try validatedNotionIdentifier(update.notionTargetID),
            apiVersion: nonEmpty(notion["apiVersion"] as? String) ?? "2026-03-11",
            titlePropertyName: propertyNames.title,
            sourceHashPropertyName: propertyNames.sourceHash,
            additionalProperties: additionalProperties
        )
    }

    private func loadDocument() throws -> [String: Any] {
        guard fileManager.fileExists(atPath: configURL.path) else {
            return defaultDocument()
        }
        do {
            let values = try configURL.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values.isSymbolicLink != true else {
                throw GUISettingsError.invalidConfiguration
            }
            let data = try Data(contentsOf: configURL)
            guard let document = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw GUISettingsError.invalidConfiguration
            }
            return document
        } catch let error as GUISettingsError {
            throw error
        } catch {
            throw GUISettingsError.invalidConfiguration
        }
    }

    private func snapshot(from document: [String: Any]) throws -> GUISettingsSnapshot {
        let gemini = object(document["gemini"])
        let notion = object(document["notion"])
        let paths = object(document["paths"])
        let dataSourceID = nonEmpty(notion["dataSourceID"] as? String)
        let databaseID = nonEmpty(notion["databaseID"] as? String)
        let targetKind: NotionTargetKind = dataSourceID != nil || databaseID == nil
            ? .dataSource
            : .database
        let targetID = dataSourceID ?? databaseID ?? ""
        let titlePropertyName = nonEmpty(notion["titleProperty"] as? String) ?? "Name"
        let sourceHashPropertyName = nonEmpty(notion["sourceHashProperty"] as? String)
            ?? "Source Hash"
        let additionalProperties = decodedAdditionalProperties(
            notion["additionalProperties"]
        )
        let inboxPath = nonEmpty(paths["inbox"] as? String)
            ?? homeDirectory.appendingPathComponent("Documents/MeetingRecordings").path
        let inboxURL = URL(
            fileURLWithPath: (inboxPath as NSString).expandingTildeInPath,
            isDirectory: true
        ).standardizedFileURL

        return GUISettingsSnapshot(
            hasGeminiAPIKey: isConfiguredSecret(gemini["apiKey"] as? String),
            hasNotionAPIKey: isConfiguredSecret(notion["apiKey"] as? String),
            notionTargetKind: targetKind,
            notionTargetID: targetID,
            titlePropertyName: titlePropertyName,
            sourceHashPropertyName: sourceHashPropertyName,
            additionalProperties: additionalProperties,
            inboxURL: inboxURL
        )
    }

    private func defaultDocument() -> [String: Any] {
        [
            "gemini": [
                "apiKey": "",
                "model": "gemini-3.6-flash",
                "fallbackModels": ["gemini-3.5-flash", "gemini-3.5-flash-lite"],
                "promptPath": NSNull(),
                "requestTimeoutSeconds": 600,
                "fileProcessingTimeoutSeconds": 300
            ],
            "notion": [
                "apiKey": "",
                "dataSourceID": NSNull(),
                "databaseID": NSNull(),
                "titleProperty": "Name",
                "sourceHashProperty": "Source Hash",
                "additionalProperties": [],
                "apiVersion": "2026-03-11",
                "requestTimeoutSeconds": 60
            ],
            "paths": [
                "inbox": homeDirectory.appendingPathComponent(
                    "Documents/MeetingRecordings"
                ).path,
                "state": homeDirectory.appendingPathComponent(
                    "Library/Application Support/MeetingMinutes"
                ).path,
                "log": homeDirectory.appendingPathComponent(
                    "Library/Logs/MeetingMinutes/meeting-minutes.log"
                ).path
            ],
            "processing": [
                "stabilityIntervalSeconds": 2,
                "stabilitySampleCount": 3,
                "stabilityTimeoutSeconds": 1_800,
                "maxRetryAttempts": 3,
                "retryBaseDelaySeconds": 1
            ],
            "collector": [
                "voiceMemosPath": homeDirectory.appendingPathComponent(
                    "Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings"
                ).path,
                "voiceMemosMetadataPath": homeDirectory.appendingPathComponent(
                    "Library/Group Containers/group.com.apple.VoiceMemos.shared"
                ).path,
                "voiceMemosFolderName": "회의록"
            ]
        ]
    }

    private func validatedNotionIdentifier(_ value: String) throws -> String {
        guard let value = nonEmpty(value) else {
            throw GUISettingsError.invalidNotionTargetID
        }
        let normalized = value.replacingOccurrences(of: "-", with: "")
        guard normalized.count == 32,
              normalized.allSatisfy(\.isHexDigit) else {
            throw GUISettingsError.invalidNotionTargetID
        }
        return value
    }

    private func validatedPropertyNames(
        title: String,
        sourceHash: String
    ) throws -> (title: String, sourceHash: String) {
        guard let title = nonEmpty(title),
              let sourceHash = nonEmpty(sourceHash),
              title.count <= 100,
              sourceHash.count <= 100,
              title != sourceHash else {
            throw GUISettingsError.invalidNotionPropertyName
        }
        return (title, sourceHash)
    }

    private func validatedAdditionalProperties(
        _ properties: [NotionAdditionalProperty],
        reservedNames: Set<String>
    ) throws -> [NotionAdditionalProperty] {
        guard properties.count <= 20 else {
            throw GUISettingsError.invalidNotionPropertyName
        }
        var names = reservedNames
        return try properties.map { property in
            guard let name = nonEmpty(property.name),
                  name.count <= 100,
                  names.insert(name).inserted else {
                throw GUISettingsError.invalidNotionPropertyName
            }
            return NotionAdditionalProperty(name: name, valueSource: property.valueSource)
        }
    }

    private func decodedAdditionalProperties(_ value: Any?) -> [NotionAdditionalProperty] {
        guard let rows = value as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let name = nonEmpty(row["name"] as? String),
                  let rawValue = row["valueSource"] as? String,
                  let valueSource = NotionPropertyValueSource(rawValue: rawValue) else {
                return nil
            }
            return NotionAdditionalProperty(name: name, valueSource: valueSource)
        }
    }

    private func validatedInboxURL(_ value: URL) throws -> URL {
        guard value.isFileURL else { throw GUISettingsError.invalidInbox }
        let normalized = value.standardizedFileURL.resolvingSymlinksInPath()
        let normalizedHome = homeDirectory.standardizedFileURL.resolvingSymlinksInPath()
        guard normalized.path != "/", normalized != normalizedHome else {
            throw GUISettingsError.invalidInbox
        }
        return normalized
    }

    private func prepareInbox(at url: URL) throws {
        do {
            try createPrivateDirectory(url)
            for name in [".incoming", ".processing", "completed", "failed"] {
                try createPrivateDirectory(url.appendingPathComponent(name, isDirectory: true))
            }
        } catch {
            throw GUISettingsError.invalidInbox
        }
    }

    private func createPrivateDirectory(_ url: URL) throws {
        try fileManager.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private func write(_ document: [String: Any]) throws {
        do {
            let directory = configURL.deletingLastPathComponent()
            try createPrivateDirectory(directory)
            let data = try JSONSerialization.data(
                withJSONObject: document,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            try data.write(to: configURL, options: .atomic)
            try fileManager.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: configURL.path
            )
        } catch {
            throw GUISettingsError.configurationWriteFailed
        }
    }

    private func object(_ value: Any?) -> [String: Any] {
        value as? [String: Any] ?? [:]
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        return value
    }

    private func isConfiguredSecret(_ value: String?) -> Bool {
        guard let value = nonEmpty(value) else { return false }
        return !value.lowercased().hasPrefix("replace-with-")
    }
}
