import Foundation
import XCTest
@testable import MeetingMinutesCLI

final class VoiceMemoImporterTests: XCTestCase {
    private var temporaryRoot: URL!
    private var source: URL!
    private var inbox: URL!
    private var openFileChecker: OpenFileCheckerStub!
    private var playabilityChecker: PlayabilityCheckerStub!
    private var snapshotProvider: LocalSnapshotProvider!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryRoot,
            withIntermediateDirectories: true
        )
        source = temporaryRoot.appendingPathComponent("source.m4a")
        inbox = temporaryRoot.appendingPathComponent("inbox", isDirectory: true)
        try Data("test-audio-data".utf8).write(to: source)
        openFileChecker = OpenFileCheckerStub()
        playabilityChecker = PlayabilityCheckerStub()
        snapshotProvider = LocalSnapshotProvider()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    func testImportPreservesOriginalAndPublishesOnlyCompletedCopy() async throws {
        let originalData = try Data(contentsOf: source)
        let candidate = try makeCandidate()
        let importer = makeImporter()

        let destination = try await importer.importRecording(
            candidate,
            destinationFileName: "voice-memo-test.m4a"
        )
        try importer.finalizeImport(destinationFileName: "voice-memo-test.m4a")

        XCTAssertEqual(try Data(contentsOf: source), originalData)
        XCTAssertEqual(try Data(contentsOf: destination), originalData)
        let incoming = inbox.appendingPathComponent(".incoming", isDirectory: true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: incoming.path), [])
        XCTAssertTrue(playabilityChecker.validatedURLs.contains(source))
    }

    func testExistingCompletedCopyIsReconciledWithoutDuplicate() async throws {
        let candidate = try makeCandidate()
        let importer = makeImporter()

        let first = try await importer.importRecording(
            candidate,
            destinationFileName: "voice-memo-test.m4a"
        )
        let second = try await importer.importRecording(
            candidate,
            destinationFileName: "voice-memo-test.m4a"
        )

        XCTAssertEqual(first, second)
        let publishedFiles = try FileManager.default.contentsOfDirectory(
            at: inbox,
            includingPropertiesForKeys: nil
        )
            .filter { !$0.lastPathComponent.hasPrefix(".") }
        XCTAssertEqual(
            publishedFiles.map { $0.resolvingSymlinksInPath() },
            [first.resolvingSymlinksInPath()]
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testReceiptPreventsRepublishAfterFolderActionClaimsPublishedFile() async throws {
        let candidate = try makeCandidate()
        let importer = makeImporter()
        let destinationName = "voice-memo-test.m4a"
        let published = try await importer.importRecording(
            candidate,
            destinationFileName: destinationName
        )
        let claimed = temporaryRoot.appendingPathComponent("claimed.m4a")
        try FileManager.default.moveItem(at: published, to: claimed)

        let reconciled = try await importer.importRecording(
            candidate,
            destinationFileName: destinationName
        )

        XCTAssertEqual(reconciled, published)
        XCTAssertFalse(FileManager.default.fileExists(atPath: published.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: claimed.path))
        try importer.finalizeImport(destinationFileName: destinationName)
        let incoming = inbox.appendingPathComponent(".incoming", isDirectory: true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: incoming.path), [])
    }

    func testOpenSourceIsNotCopied() async throws {
        let candidate = try makeCandidate()
        openFileChecker.isOpen = true

        do {
            _ = try await makeImporter().importRecording(
                candidate,
                destinationFileName: "voice-memo-test.m4a"
            )
            XCTFail("열린 원본은 복사하지 않아야 합니다.")
        } catch CollectorError.recordingNotReady {
            XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
            XCTAssertFalse(
                FileManager.default.fileExists(
                    atPath: inbox.appendingPathComponent("voice-memo-test.m4a").path
                )
            )
        } catch {
            XCTFail("예상하지 못한 오류: \(error)")
        }
    }

    private func makeImporter() -> VoiceMemoImporter {
        VoiceMemoImporter(
            inbox: inbox,
            openFileChecker: openFileChecker,
            playabilityChecker: playabilityChecker,
            snapshotProvider: snapshotProvider
        )
    }

    private func makeCandidate() throws -> VoiceMemoCandidate {
        VoiceMemoCandidate(
            relativePath: source.lastPathComponent,
            url: source,
            fileIdentifier: "test-identifier",
            snapshot: try snapshotProvider.snapshot(for: source)
        )
    }
}

private final class OpenFileCheckerStub: OpenFileChecking {
    var isOpen = false

    func isOpen(_ url: URL) throws -> Bool {
        isOpen
    }
}

private final class PlayabilityCheckerStub: AudioPlayabilityChecking {
    private(set) var validatedURLs: [URL] = []

    func validate(_ url: URL) async throws {
        validatedURLs.append(url)
    }
}

private struct LocalSnapshotProvider: FileSnapshotProviding {
    func snapshot(for url: URL) throws -> FileSnapshot {
        let values = try url.resourceValues(forKeys: [
            .fileSizeKey,
            .contentModificationDateKey
        ])
        return FileSnapshot(
            size: Int64(try XCTUnwrap(values.fileSize)),
            modificationDate: try XCTUnwrap(values.contentModificationDate)
        )
    }
}
