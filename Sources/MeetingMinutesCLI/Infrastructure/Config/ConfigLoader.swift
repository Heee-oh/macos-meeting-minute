import Foundation
import MeetingMinutesIPC

struct ConfigLoader {
    private let environment: [String: String]
    private let fileManager: FileManager

    init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) {
        self.environment = environment
        self.fileManager = fileManager
    }

    func load(
        configPath: String?,
        requiresRemoteServices: Bool = true
    ) throws -> AppConfig {
        let applicationSupport = try applicationSupportDirectory()
        let selectedConfigURL = URL(
            fileURLWithPath: expandPath(
                configPath ?? applicationSupport
                    .appendingPathComponent("config.json")
                    .path
            )
        )

        if configPath != nil, !fileManager.fileExists(atPath: selectedConfigURL.path) {
            throw ProcessingError.invalidConfiguration(
                "지정한 설정 파일을 찾을 수 없습니다: \(selectedConfigURL.path)"
            )
        }

        let fileConfig: FileConfig
        if fileManager.fileExists(atPath: selectedConfigURL.path) {
            do {
                let attributes = try fileManager.attributesOfItem(atPath: selectedConfigURL.path)
                if let permissions = attributes[.posixPermissions] as? NSNumber,
                   permissions.intValue & 0o077 != 0 {
                    throw ProcessingError.invalidConfiguration(
                        "설정 파일 권한을 600으로 제한하세요: \(selectedConfigURL.path)"
                    )
                }
                let data = try Data(contentsOf: selectedConfigURL)
                fileConfig = try JSONDecoder().decode(FileConfig.self, from: data)
            } catch let error as ProcessingError {
                throw error
            } catch {
                throw ProcessingError.invalidConfiguration(
                    "설정 파일을 읽을 수 없습니다: \(selectedConfigURL.path)"
                )
            }
        } else {
            fileConfig = FileConfig()
        }

        let apiKey = nonEmpty(environment["GEMINI_API_KEY"] ?? fileConfig.gemini?.apiKey)
        let notionKey = nonEmpty(environment["NOTION_API_KEY"] ?? fileConfig.notion?.apiKey)
        let inboxPath = nonEmpty(environment["MEETING_INBOX_PATH"] ?? fileConfig.paths?.inbox)

        if requiresRemoteServices {
            guard apiKey != nil else {
                throw ProcessingError.invalidConfiguration("GEMINI_API_KEY가 설정되지 않았습니다.")
            }
            guard notionKey != nil else {
                throw ProcessingError.invalidConfiguration("NOTION_API_KEY가 설정되지 않았습니다.")
            }
        }
        guard let inboxPath else {
            throw ProcessingError.invalidConfiguration("회의 녹음 감시 폴더 경로가 설정되지 않았습니다.")
        }

        let dataSourceID = nonEmpty(
            environment["NOTION_DATA_SOURCE_ID"] ?? fileConfig.notion?.dataSourceID
        )
        let databaseID = nonEmpty(
            environment["NOTION_DATABASE_ID"] ?? fileConfig.notion?.databaseID
        )
        guard !requiresRemoteServices || dataSourceID != nil || databaseID != nil else {
            throw ProcessingError.invalidConfiguration(
                "NOTION_DATA_SOURCE_ID 또는 NOTION_DATABASE_ID가 필요합니다."
            )
        }

        let statePath = environment["MEETING_STATE_PATH"]
            ?? fileConfig.paths?.state
            ?? applicationSupport.path
        let defaultLogPath = try logDirectory()
            .appendingPathComponent("meeting-minutes.log")
            .path
        let logPath = environment["MEETING_LOG_PATH"]
            ?? fileConfig.paths?.log
            ?? defaultLogPath
        let promptURL = try resolvePromptURL(
            path: environment["GEMINI_PROMPT_PATH"] ?? fileConfig.gemini?.promptPath
        )
        let defaultVoiceMemosPath = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Group Containers", isDirectory: true)
            .appendingPathComponent("group.com.apple.VoiceMemos.shared", isDirectory: true)
            .appendingPathComponent("Recordings", isDirectory: true)
            .path
        let voiceMemosPath = environment["VOICE_MEMOS_PATH"]
            ?? fileConfig.collector?.voiceMemosPath
            ?? defaultVoiceMemosPath
        let defaultMetadataPath = canonicalURL(voiceMemosPath)
            .deletingLastPathComponent()
            .path
        let voiceMemosMetadataPath = environment["VOICE_MEMOS_METADATA_PATH"]
            ?? fileConfig.collector?.voiceMemosMetadataPath
            ?? defaultMetadataPath
        let voiceMemosFolderName = nonEmpty(
            environment["VOICE_MEMOS_FOLDER_NAME"]
                ?? fileConfig.collector?.voiceMemosFolderName
        )

        let stabilitySampleCount = fileConfig.processing?.stabilitySampleCount ?? 3
        let maxRetryAttempts = fileConfig.processing?.maxRetryAttempts ?? 3
        let geminiRequestTimeout = fileConfig.gemini?.requestTimeoutSeconds ?? 600
        let geminiProcessingTimeout = fileConfig.gemini?.fileProcessingTimeoutSeconds ?? 300
        let notionRequestTimeout = fileConfig.notion?.requestTimeoutSeconds ?? 60
        let stabilityInterval = fileConfig.processing?.stabilityIntervalSeconds ?? 2
        let stabilityTimeout = fileConfig.processing?.stabilityTimeoutSeconds ?? 1_800
        let retryBaseDelay = fileConfig.processing?.retryBaseDelaySeconds ?? 1
        let titleProperty = nonEmpty(fileConfig.notion?.titleProperty) ?? "Name"
        let sourceHashProperty = nonEmpty(fileConfig.notion?.sourceHashProperty)
            ?? "Source Hash"
        let additionalProperties = try validatedAdditionalProperties(
            fileConfig.notion?.additionalProperties ?? [],
            reservedNames: [titleProperty, sourceHashProperty]
        )
        let primaryModel = nonEmpty(environment["GEMINI_MODEL"] ?? fileConfig.gemini?.model)
            ?? "gemini-3.6-flash"
        let fallbackModels = try validatedFallbackModels(
            environment["GEMINI_FALLBACK_MODELS"].map {
                $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            } ?? fileConfig.gemini?.fallbackModels
                ?? ["gemini-3.5-flash", "gemini-3.5-flash-lite"],
            primaryModel: primaryModel
        )
        guard stabilitySampleCount >= 2 else {
            throw ProcessingError.invalidConfiguration("stabilitySampleCount는 2 이상이어야 합니다.")
        }
        guard maxRetryAttempts >= 1 else {
            throw ProcessingError.invalidConfiguration("maxRetryAttempts는 1 이상이어야 합니다.")
        }
        guard geminiRequestTimeout > 0,
              geminiProcessingTimeout > 0,
              notionRequestTimeout > 0,
              stabilityInterval > 0,
              stabilityTimeout > 0,
              retryBaseDelay > 0 else {
            throw ProcessingError.invalidConfiguration("시간 관련 설정은 0보다 커야 합니다.")
        }

        return AppConfig(
            gemini: .init(
                apiKey: apiKey ?? "",
                model: primaryModel,
                fallbackModels: fallbackModels,
                promptURL: promptURL,
                requestTimeoutSeconds: geminiRequestTimeout,
                fileProcessingTimeoutSeconds: geminiProcessingTimeout
            ),
            notion: .init(
                apiKey: notionKey ?? "",
                dataSourceID: dataSourceID,
                databaseID: databaseID,
                titleProperty: titleProperty,
                sourceHashProperty: sourceHashProperty,
                additionalProperties: additionalProperties,
                apiVersion: nonEmpty(fileConfig.notion?.apiVersion) ?? "2026-03-11",
                requestTimeoutSeconds: notionRequestTimeout
            ),
            paths: .init(
                inbox: canonicalURL(inboxPath),
                state: canonicalURL(statePath),
                log: canonicalURL(logPath)
            ),
            processing: .init(
                stabilityIntervalSeconds: stabilityInterval,
                stabilitySampleCount: stabilitySampleCount,
                stabilityTimeoutSeconds: stabilityTimeout,
                maxRetryAttempts: maxRetryAttempts,
                retryBaseDelaySeconds: retryBaseDelay
            ),
            collector: .init(
                voiceMemosStorage: canonicalURL(voiceMemosPath),
                voiceMemosMetadataRoot: canonicalURL(voiceMemosMetadataPath),
                voiceMemosFolderName: voiceMemosFolderName
            )
        )
    }

    private func resolvePromptURL(path: String?) throws -> URL {
        if let path = nonEmpty(path) {
            let url = canonicalURL(path)
            guard fileManager.isReadableFile(atPath: url.path) else {
                throw ProcessingError.invalidConfiguration(
                    "회의록 프롬프트 파일을 읽을 수 없습니다: \(url.path)"
                )
            }
            return url
        }

        guard let bundledURL = Bundle.module.url(
            forResource: "meeting-minutes-prompt.ko",
            withExtension: "txt"
        ) else {
            throw ProcessingError.invalidConfiguration("기본 회의록 프롬프트를 찾을 수 없습니다.")
        }
        return bundledURL
    }

    private func applicationSupportDirectory() throws -> URL {
        guard let base = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw ProcessingError.invalidConfiguration("Application Support 경로를 찾을 수 없습니다.")
        }
        return base.appendingPathComponent("MeetingMinutes", isDirectory: true)
    }

    private func logDirectory() throws -> URL {
        guard let base = fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first else {
            throw ProcessingError.invalidConfiguration("사용자 Library 경로를 찾을 수 없습니다.")
        }
        return base
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("MeetingMinutes", isDirectory: true)
    }

    private func canonicalURL(_ path: String) -> URL {
        URL(fileURLWithPath: expandPath(path))
            .standardizedFileURL
            .resolvingSymlinksInPath()
    }

    private func expandPath(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        return value
    }

    private func validatedFallbackModels(
        _ values: [String],
        primaryModel: String
    ) throws -> [String] {
        guard values.count <= 5 else {
            throw ProcessingError.invalidConfiguration(
                "Gemini 대체 모델은 최대 5개까지 설정할 수 있습니다."
            )
        }

        var seen = Set([primaryModel])
        return try values.compactMap { value in
            guard let model = nonEmpty(value), model.count <= 100 else {
                if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return nil
                }
                throw ProcessingError.invalidConfiguration(
                    "Gemini 모델 이름은 100자 이하여야 합니다."
                )
            }
            return seen.insert(model).inserted ? model : nil
        }
    }

    private func validatedAdditionalProperties(
        _ properties: [NotionAdditionalProperty],
        reservedNames: Set<String>
    ) throws -> [NotionAdditionalProperty] {
        guard properties.count <= 20 else {
            throw ProcessingError.invalidConfiguration(
                "Notion 추가 속성은 최대 20개까지 설정할 수 있습니다."
            )
        }

        var names = reservedNames
        return try properties.map { property in
            guard let name = nonEmpty(property.name),
                  name.count <= 100,
                  names.insert(name).inserted else {
                throw ProcessingError.invalidConfiguration(
                    "Notion 속성 이름은 서로 다른 1~100자여야 합니다."
                )
            }
            return NotionAdditionalProperty(name: name, valueSource: property.valueSource)
        }
    }
}
