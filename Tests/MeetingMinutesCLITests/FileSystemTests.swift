import Foundation
import XCTest
@testable import MeetingMinutesCLI

final class FileSystemTests: XCTestCase {
    func testStreamingSHA256() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("hello".utf8).write(to: url)

        XCTAssertEqual(
            try SHA256Hasher().hash(fileAt: url),
            "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        )
    }

    func testVoiceMemoM4AFormat() throws {
        let format = try AudioFormat.detect(from: URL(fileURLWithPath: "/tmp/recording.m4a"))
        XCTAssertEqual(format.mimeType, "audio/m4a")
    }

    func testVoiceMemoScannerReturnsOnlyRegularM4AFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let first = root.appendingPathComponent("first.m4a")
        let second = nested.appendingPathComponent("second.M4A")
        let ignored = root.appendingPathComponent("ignored.mp3")
        let symbolicLink = root.appendingPathComponent("linked.m4a")
        try Data("first".utf8).write(to: first)
        try Data("second".utf8).write(to: second)
        try Data("ignored".utf8).write(to: ignored)
        try FileManager.default.createSymbolicLink(at: symbolicLink, withDestinationURL: first)

        let candidates = try VoiceMemoScanner(storageURL: root).scan()

        XCTAssertEqual(candidates.map(\.relativePath), ["first.m4a", "nested/second.M4A"])
    }

    func testJobStoreRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = JobStore(root: root)
        try store.prepareDirectories()

        let job = JobRecord(
            contentHash: String(repeating: "a", count: 64),
            originalName: "meeting.m4a",
            currentPath: "/tmp/meeting.m4a",
            fileSize: 10,
            sourceModificationDate: Date(timeIntervalSince1970: 1_700_000_000),
            promptHash: String(repeating: "b", count: 64),
            geminiModel: "test-model",
            now: Date(timeIntervalSince1970: 1_700_000_001)
        )

        try store.saveJob(job)
        XCTAssertEqual(try store.loadJob(hash: job.contentHash), job)
    }
}
