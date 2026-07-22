import Foundation
import XCTest
@testable import MeetingMinutesCLI

final class ConfigLoaderTests: XCTestCase {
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
    }
}
