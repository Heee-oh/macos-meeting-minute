import Foundation
import XCTest
@testable import MeetingMinutesCLI

final class VoiceMemoCollectorTests: XCTestCase {
    private var temporaryRoot: URL!
    private var scanner: CollectorScannerStub!
    private var importer: RecordingImporterSpy!
    private var store: CollectorStateStore!
    private var logger: FileLogger!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryRoot,
            withIntermediateDirectories: true
        )
        scanner = CollectorScannerStub()
        importer = RecordingImporterSpy(destinationRoot: temporaryRoot)
        store = CollectorStateStore(root: temporaryRoot.appendingPathComponent("state"))
        logger = try FileLogger(url: temporaryRoot.appendingPathComponent("collector.log"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    func testFirstRunRegistersExistingRecordingsAsBaseline() async throws {
        scanner.candidates = [candidate(identifier: "existing")]
        let collector = makeCollector()

        let succeeded = await collector.run()

        XCTAssertTrue(succeeded)
        XCTAssertEqual(importer.importCount, 0)
        let state = try XCTUnwrap(store.load())
        XCTAssertEqual(state.recordings["existing"]?.status, .baseline)
    }

    func testNewStableRecordingImportsExactlyOnceAcrossRuns() async throws {
        let collector = makeCollector()
        await assertRunSucceeds(collector)

        scanner.candidates = [candidate(identifier: "new")]
        await assertRunSucceeds(collector)
        XCTAssertEqual(importer.importCount, 0)

        await assertRunSucceeds(collector)
        XCTAssertEqual(importer.importCount, 1)

        await assertRunSucceeds(collector)
        XCTAssertEqual(importer.importCount, 1)
        let state = try XCTUnwrap(store.load())
        XCTAssertEqual(state.recordings["new"]?.status, .imported)
    }

    func testChangedMetadataRestartsTwoObservationRequirement() async {
        let collector = makeCollector()
        await assertRunSucceeds(collector)

        scanner.candidates = [candidate(identifier: "changing", size: 10, modifiedAt: 100)]
        await assertRunSucceeds(collector)

        scanner.candidates = [candidate(identifier: "changing", size: 20, modifiedAt: 101)]
        await assertRunSucceeds(collector)
        XCTAssertEqual(importer.importCount, 0)

        await assertRunSucceeds(collector)
        XCTAssertEqual(importer.importCount, 1)
    }

    func testNotReadyRecordingRemainsPendingAndRetriesWithoutDuplication() async throws {
        let collector = makeCollector()
        await assertRunSucceeds(collector)
        scanner.candidates = [candidate(identifier: "open")]
        await assertRunSucceeds(collector)

        importer.isReady = false
        await assertRunSucceeds(collector)
        XCTAssertEqual(importer.importCount, 1)
        XCTAssertEqual(try XCTUnwrap(store.load()).recordings["open"]?.status, .pending)

        importer.isReady = true
        await assertRunSucceeds(collector)
        XCTAssertEqual(importer.importCount, 2)
        XCTAssertEqual(try XCTUnwrap(store.load()).recordings["open"]?.status, .imported)

        await assertRunSucceeds(collector)
        XCTAssertEqual(importer.importCount, 2)
    }

    private func makeCollector() -> VoiceMemoCollector {
        VoiceMemoCollector(
            scanner: scanner,
            importer: importer,
            store: store,
            notifier: NotificationSpy(),
            logger: logger,
            now: { Date(timeIntervalSince1970: 1_700_000_000) }
        )
    }

    private func candidate(
        identifier: String,
        size: Int64 = 10,
        modifiedAt: TimeInterval = 100
    ) -> VoiceMemoCandidate {
        VoiceMemoCandidate(
            relativePath: "\(identifier).m4a",
            url: temporaryRoot.appendingPathComponent("\(identifier).m4a"),
            fileIdentifier: identifier,
            snapshot: FileSnapshot(
                size: size,
                modificationDate: Date(timeIntervalSince1970: modifiedAt)
            )
        )
    }

    private func assertRunSucceeds(_ collector: VoiceMemoCollector) async {
        let succeeded = await collector.run()
        XCTAssertTrue(succeeded)
    }
}

private final class CollectorScannerStub: VoiceMemoScanning {
    var candidates: [VoiceMemoCandidate] = []

    func scan() throws -> [VoiceMemoCandidate] {
        candidates
    }

    func snapshot(for url: URL) throws -> FileSnapshot {
        guard let candidate = candidates.first(where: { $0.url == url }) else {
            throw CollectorError.recordingNotReady
        }
        return candidate.snapshot
    }
}

private final class RecordingImporterSpy: RecordingImporting {
    private let destinationRoot: URL
    var importCount = 0
    var isReady = true

    init(destinationRoot: URL) {
        self.destinationRoot = destinationRoot
    }

    func importRecording(
        _ candidate: VoiceMemoCandidate,
        destinationFileName: String
    ) async throws -> URL {
        importCount += 1
        guard isReady else { throw CollectorError.recordingNotReady }
        return destinationRoot.appendingPathComponent(destinationFileName)
    }
}

private final class NotificationSpy: NotificationService {
    private(set) var notifications: [(title: String, message: String)] = []

    func notify(title: String, message: String) throws {
        notifications.append((title, message))
    }
}
