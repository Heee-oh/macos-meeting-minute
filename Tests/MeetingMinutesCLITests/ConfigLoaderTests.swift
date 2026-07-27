import Foundation
import MeetingMinutesIPC
import XCTest
@testable import MeetingMinutesCLI

final class ConfigLoaderTests: XCTestCase {
    func testPublicConfigTemplateUsesPlaceholdersAndValidJSON() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let templateURL = repositoryRoot
            .appendingPathComponent("Configuration", isDirectory: true)
            .appendingPathComponent("config.example.json")
        let data = try Data(contentsOf: templateURL)
        let document = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let gemini = try XCTUnwrap(document["gemini"] as? [String: Any])
        let notion = try XCTUnwrap(document["notion"] as? [String: Any])

        XCTAssertEqual(
            gemini["apiKey"] as? String,
            "replace-with-gemini-api-key"
        )
        XCTAssertEqual(
            notion["apiKey"] as? String,
            "replace-with-notion-api-key"
        )
        XCTAssertEqual(
            notion["dataSourceID"] as? String,
            "replace-with-notion-data-source-id"
        )
    }

    func testCollectorFolderAndDefaultMetadataRootAreLoaded() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let recordings = root
            .appendingPathComponent("VoiceMemos", isDirectory: true)
            .appendingPathComponent("Recordings", isDirectory: true)
        let inbox = root.appendingPathComponent("inbox", isDirectory: true)
        let configURL = root.appendingPathComponent("config.json")
        let config = """
        {
          "paths": { "inbox": "\(inbox.path)" },
          "notion": {
            "additionalProperties": [
              { "name": "생성 날짜", "valueSource": "createdTime" },
              { "name": "회의 날짜", "valueSource": "recordingDate" }
            ]
          },
          "collector": {
            "voiceMemosPath": "\(recordings.path)",
            "voiceMemosFolderName": "회의록"
          }
        }
        """
        try Data(config.utf8).write(to: configURL, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: configURL.path
        )

        let loaded = try ConfigLoader(environment: [:]).load(
            configPath: configURL.path,
            requiresRemoteServices: false
        )

        XCTAssertEqual(loaded.collector.voiceMemosStorage.path, recordings.path)
        XCTAssertEqual(
            loaded.collector.voiceMemosMetadataRoot.path,
            recordings.deletingLastPathComponent().path
        )
        XCTAssertEqual(loaded.collector.voiceMemosFolderName, "회의록")
        XCTAssertEqual(
            loaded.gemini.fallbackModels,
            ["gemini-3.5-flash", "gemini-3.5-flash-lite"]
        )
        XCTAssertEqual(
            loaded.notion.additionalProperties,
            [
                NotionAdditionalProperty(name: "생성 날짜", valueSource: .createdTime),
                NotionAdditionalProperty(name: "회의 날짜", valueSource: .recordingDate)
            ]
        )
    }

    func testFallbackModelsCanBeOverriddenByEnvironment() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let inbox = root.appendingPathComponent("inbox", isDirectory: true)

        let loaded = try ConfigLoader(
            environment: [
                "MEETING_INBOX_PATH": inbox.path,
                "GEMINI_MODEL": "primary-model",
                "GEMINI_FALLBACK_MODELS": " fallback-a, primary-model, fallback-b "
            ]
        ).load(configPath: nil, requiresRemoteServices: false)

        XCTAssertEqual(loaded.gemini.model, "primary-model")
        XCTAssertEqual(loaded.gemini.fallbackModels, ["fallback-a", "fallback-b"])
    }
}
