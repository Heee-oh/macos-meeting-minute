import Foundation
import MeetingMinutesIPC
import XCTest
@testable import MeetingMinutesCLI

final class DashboardBuilderTests: XCTestCase {
    private var temporaryRoot: URL!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryRoot,
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    func testBuildJoinsCollectedRecordingWithFailedJob() throws {
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        let destinationName = "voice-memo-recording.m4a"
        let collectorStore = CollectorStateStore(root: temporaryRoot)
        try collectorStore.prepareDirectories()
        let recording = CollectedRecording(
            relativePath: "private-source-name.m4a",
            displayName: "주간 제품 회의",
            fileIdentifier: "recording-id",
            status: .imported,
            lastSize: 100,
            lastModificationDate: time,
            stableObservationCount: 2,
            destinationFileName: destinationName,
            firstSeenAt: time,
            lastSeenAt: time,
            importedAt: time
        )
        try collectorStore.save(CollectorState(
            initializedAt: time,
            recordings: [recording.fileIdentifier: recording]
        ))

        let jobStore = JobStore(root: temporaryRoot)
        try jobStore.prepareDirectories()
        let hash = String(repeating: "a", count: 64)
        var job = JobRecord(
            contentHash: hash,
            originalName: destinationName,
            currentPath: "/tmp/failed.m4a",
            fileSize: 100,
            sourceModificationDate: time,
            promptHash: "prompt",
            geminiModel: "model",
            now: time
        )
        job.stage = .failed
        job.lastError = JobFailure(
            stage: .notion,
            message: "Notion 등록 실패",
            retryable: true,
            occurredAt: time
        )
        try jobStore.saveJob(job)

        let snapshot = try DashboardBuilder(stateRoot: temporaryRoot).build(limit: 10)

        let activity = try XCTUnwrap(snapshot.activities.first)
        XCTAssertEqual(activity.title, "주간 제품 회의")
        XCTAssertEqual(activity.source, .voiceMemo)
        XCTAssertEqual(activity.stage, .failed)
        XCTAssertEqual(activity.retryHash, hash)
        XCTAssertEqual(activity.errorMessage, "Notion 등록 실패")
        XCTAssertTrue(activity.retryable)
    }

    func testBuildShowsPendingCollectorRecordAndOmitsBaseline() throws {
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        let pending = recording(id: "pending", status: .pending, time: time)
        let baseline = recording(id: "baseline", status: .baseline, time: time)
        let store = CollectorStateStore(root: temporaryRoot)
        try store.prepareDirectories()
        try store.save(CollectorState(
            initializedAt: time,
            recordings: [
                pending.fileIdentifier: pending,
                baseline.fileIdentifier: baseline
            ]
        ))

        let snapshot = try DashboardBuilder(stateRoot: temporaryRoot).build(limit: 10)

        XCTAssertEqual(snapshot.activities.count, 1)
        XCTAssertEqual(snapshot.activities.first?.stage, .collectionPending)
        XCTAssertEqual(snapshot.activities.first?.source, .voiceMemo)
    }

    private func recording(
        id: String,
        status: CollectionStatus,
        time: Date
    ) -> CollectedRecording {
        CollectedRecording(
            relativePath: "\(id).m4a",
            fileIdentifier: id,
            status: status,
            lastSize: 100,
            lastModificationDate: time,
            stableObservationCount: 1,
            destinationFileName: "\(id)-destination.m4a",
            firstSeenAt: time,
            lastSeenAt: time,
            importedAt: nil
        )
    }
}
