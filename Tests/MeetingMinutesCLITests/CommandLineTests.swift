import XCTest
@testable import MeetingMinutesCLI

final class CommandLineTests: XCTestCase {
    func testProcessCommandParsesConfigAndMultipleFiles() throws {
        let command = try CommandLineParser().parse(arguments: [
            "process",
            "--config", "/tmp/config.json",
            "/tmp/a.m4a",
            "/tmp/b.mp3"
        ])

        guard case .process(let files, let configPath) = command else {
            return XCTFail("process 명령이어야 합니다.")
        }
        XCTAssertEqual(configPath, "/tmp/config.json")
        XCTAssertEqual(files.map(\.lastPathComponent), ["a.m4a", "b.mp3"])
    }

    func testRetryHashRejectsInvalidHash() {
        XCTAssertThrowsError(
            try CommandLineParser().parse(arguments: ["retry", "--hash", "invalid"])
        )
    }

    func testCollectCommandParsesConfig() throws {
        let command = try CommandLineParser().parse(arguments: [
            "collect", "--config", "/tmp/config.json"
        ])

        guard case .collect(let configPath) = command else {
            return XCTFail("collect 명령이어야 합니다.")
        }
        XCTAssertEqual(configPath, "/tmp/config.json")
    }

    func testVoiceMemoSchemaDiagnosticParsesStorage() throws {
        let command = try CommandLineParser().parse(arguments: [
            "diagnose-voice-memos",
            "--storage", "/tmp/voice-memos",
            "--schema-only"
        ])

        guard case .diagnoseVoiceMemos(let storageURL) = command else {
            return XCTFail("diagnose-voice-memos 명령이어야 합니다.")
        }
        XCTAssertEqual(storageURL?.path, "/tmp/voice-memos")
    }

    func testStatusCommandParsesLimit() throws {
        let command = try CommandLineParser().parse(arguments: [
            "status", "--json", "--limit", "25", "--config", "/tmp/config.json"
        ])

        guard case .status(let limit, let configPath) = command else {
            return XCTFail("status 명령이어야 합니다.")
        }
        XCTAssertEqual(limit, 25)
        XCTAssertEqual(configPath, "/tmp/config.json")
    }
}
