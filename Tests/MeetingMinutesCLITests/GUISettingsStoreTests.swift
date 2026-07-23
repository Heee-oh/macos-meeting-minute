import Foundation
import MeetingMinutesIPC
import XCTest
@testable import MeetingMinutesGUI

final class GUISettingsStoreTests: XCTestCase {
    private var temporaryRoot: URL!
    private var configURL: URL!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        configURL = temporaryRoot
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("MeetingMinutes", isDirectory: true)
            .appendingPathComponent("config.json")
        try FileManager.default.createDirectory(
            at: configURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    func testLoadDoesNotExposeStoredSecrets() throws {
        try writeConfig(
            geminiKey: "stored-gemini-key",
            notionKey: "stored-notion-key",
            inbox: temporaryRoot.appendingPathComponent("OldInbox").path
        )
        let store = GUISettingsStore(
            configURL: configURL,
            homeDirectory: temporaryRoot
        )

        let snapshot = try store.load()

        XCTAssertTrue(snapshot.hasGeminiAPIKey)
        XCTAssertTrue(snapshot.hasNotionAPIKey)
        XCTAssertEqual(snapshot.notionTargetKind, .dataSource)
        XCTAssertEqual(snapshot.notionTargetID, "1234567890abcdef1234567890abcdef")
        XCTAssertEqual(snapshot.titlePropertyName, "Name")
        XCTAssertEqual(snapshot.sourceHashPropertyName, "Source Hash")
        XCTAssertEqual(snapshot.additionalProperties, [])
    }

    func testMissingConfigurationLoadsSafeEditableDefaults() throws {
        let store = GUISettingsStore(
            configURL: configURL,
            homeDirectory: temporaryRoot
        )

        let snapshot = try store.load()

        XCTAssertFalse(snapshot.hasGeminiAPIKey)
        XCTAssertFalse(snapshot.hasNotionAPIKey)
        XCTAssertEqual(snapshot.notionTargetKind, .dataSource)
        XCTAssertEqual(snapshot.notionTargetID, "")
        XCTAssertEqual(snapshot.titlePropertyName, "Name")
        XCTAssertEqual(snapshot.sourceHashPropertyName, "Source Hash")
        XCTAssertEqual(snapshot.additionalProperties, [])
        let expectedInbox = URL(
            fileURLWithPath: temporaryRoot
                .appendingPathComponent("Documents/MeetingRecordings")
                .path,
            isDirectory: true
        )
        XCTAssertEqual(snapshot.inboxURL, expectedInbox)
    }

    func testSavePreservesKeysAndUnknownValuesWhilePreparingInbox() throws {
        try writeConfig(
            geminiKey: "stored-gemini-key",
            notionKey: "stored-notion-key",
            inbox: temporaryRoot.appendingPathComponent("OldInbox").path
        )
        let newInbox = temporaryRoot.appendingPathComponent("NewInbox", isDirectory: true)
        let store = GUISettingsStore(
            configURL: configURL,
            homeDirectory: temporaryRoot
        )

        let snapshot = try store.save(
            GUISettingsUpdate(
                geminiAPIKeyReplacement: "",
                notionAPIKeyReplacement: nil,
                notionTargetKind: .database,
                notionTargetID: "abcdefabcdefabcdefabcdefabcdefab",
                titlePropertyName: "회의록",
                sourceHashPropertyName: "원본 해시",
                additionalProperties: [
                    NotionAdditionalProperty(
                        name: "생성 날짜",
                        valueSource: .createdTime
                    ),
                    NotionAdditionalProperty(
                        name: "회의 날짜",
                        valueSource: .recordingDate
                    ),
                    NotionAdditionalProperty(
                        name: "원본 파일명",
                        valueSource: .sourceFileName
                    )
                ],
                inboxURL: newInbox
            )
        )

        let document = try readConfig()
        let gemini = try XCTUnwrap(document["gemini"] as? [String: Any])
        let notion = try XCTUnwrap(document["notion"] as? [String: Any])
        XCTAssertEqual(gemini["apiKey"] as? String, "stored-gemini-key")
        XCTAssertEqual(notion["apiKey"] as? String, "stored-notion-key")
        XCTAssertEqual(notion["databaseID"] as? String, "abcdefabcdefabcdefabcdefabcdefab")
        XCTAssertTrue(notion["dataSourceID"] is NSNull)
        XCTAssertEqual(notion["titleProperty"] as? String, "회의록")
        XCTAssertEqual(notion["sourceHashProperty"] as? String, "원본 해시")
        let additionalProperties = try XCTUnwrap(
            notion["additionalProperties"] as? [[String: String]]
        )
        XCTAssertEqual(additionalProperties.count, 3)
        XCTAssertEqual(additionalProperties[0]["name"], "생성 날짜")
        XCTAssertEqual(additionalProperties[0]["valueSource"], "createdTime")
        XCTAssertEqual(
            snapshot.additionalProperties,
            [
                NotionAdditionalProperty(name: "생성 날짜", valueSource: .createdTime),
                NotionAdditionalProperty(name: "회의 날짜", valueSource: .recordingDate),
                NotionAdditionalProperty(name: "원본 파일명", valueSource: .sourceFileName)
            ]
        )
        XCTAssertEqual(document["customValue"] as? String, "preserved")
        XCTAssertEqual(snapshot.inboxURL, newInbox)

        for name in [".incoming", ".processing", "completed", "failed"] {
            var isDirectory: ObjCBool = false
            XCTAssertTrue(
                FileManager.default.fileExists(
                    atPath: newInbox.appendingPathComponent(name).path,
                    isDirectory: &isDirectory
                )
            )
            XCTAssertTrue(isDirectory.boolValue)
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: configURL.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testSaveRejectsInvalidNotionIdentifier() throws {
        try writeConfig(
            geminiKey: "stored-gemini-key",
            notionKey: "stored-notion-key",
            inbox: temporaryRoot.appendingPathComponent("OldInbox").path
        )
        let store = GUISettingsStore(
            configURL: configURL,
            homeDirectory: temporaryRoot
        )

        XCTAssertThrowsError(
            try store.save(
                GUISettingsUpdate(
                    geminiAPIKeyReplacement: nil,
                    notionAPIKeyReplacement: nil,
                    notionTargetKind: .dataSource,
                    notionTargetID: "not-a-notion-id",
                    titlePropertyName: "Name",
                    sourceHashPropertyName: "Source Hash",
                    inboxURL: temporaryRoot.appendingPathComponent("Inbox")
                )
            )
        )
    }

    func testSaveRejectsDuplicateAdditionalPropertyNames() throws {
        try writeConfig(
            geminiKey: "stored-gemini-key",
            notionKey: "stored-notion-key",
            inbox: temporaryRoot.appendingPathComponent("OldInbox").path
        )
        let store = GUISettingsStore(
            configURL: configURL,
            homeDirectory: temporaryRoot
        )

        XCTAssertThrowsError(
            try store.save(
                GUISettingsUpdate(
                    geminiAPIKeyReplacement: nil,
                    notionAPIKeyReplacement: nil,
                    notionTargetKind: .dataSource,
                    notionTargetID: "1234567890abcdef1234567890abcdef",
                    titlePropertyName: "Name",
                    sourceHashPropertyName: "Source Hash",
                    additionalProperties: [
                        NotionAdditionalProperty(
                            name: "생성 날짜",
                            valueSource: .createdTime
                        ),
                        NotionAdditionalProperty(
                            name: "생성 날짜",
                            valueSource: .recordingDate
                        )
                    ],
                    inboxURL: temporaryRoot.appendingPathComponent("Inbox")
                )
            )
        )
    }

    private func writeConfig(geminiKey: String, notionKey: String, inbox: String) throws {
        let document: [String: Any] = [
            "gemini": ["apiKey": geminiKey, "model": "gemini-3.6-flash"],
            "notion": [
                "apiKey": notionKey,
                "dataSourceID": "1234567890abcdef1234567890abcdef",
                "databaseID": NSNull(),
                "titleProperty": "Name",
                "sourceHashProperty": "Source Hash"
            ],
            "paths": ["inbox": inbox],
            "customValue": "preserved"
        ]
        let data = try JSONSerialization.data(withJSONObject: document)
        try data.write(to: configURL, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: configURL.path
        )
    }

    private func readConfig() throws -> [String: Any] {
        let data = try Data(contentsOf: configURL)
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
    }
}
