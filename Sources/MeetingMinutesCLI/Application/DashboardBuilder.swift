import Foundation
import MeetingMinutesIPC

struct DashboardBuilder {
    private let stateRoot: URL
    private let collectorFolderName: String?
    private let fileManager: FileManager

    init(
        stateRoot: URL,
        collectorFolderName: String? = nil,
        fileManager: FileManager = .default
    ) {
        self.stateRoot = stateRoot
        self.collectorFolderName = collectorFolderName
        self.fileManager = fileManager
    }

    func build(limit: Int, now: Date = Date()) throws -> DashboardSnapshot {
        let collectorState = try CollectorStateStore(
            root: stateRoot,
            fileManager: fileManager
        ).load()
        let jobs = try JobStore(root: stateRoot, fileManager: fileManager)
            .allJobs(limit: min(max(limit, 1), 1_000))
        let collectorRecords = collectorState.map { Array($0.recordings.values) } ?? []
        let collectorByDestination = Dictionary(
            uniqueKeysWithValues: collectorRecords.map {
                ($0.destinationFileName, $0)
            }
        )
        let jobDestinations = Set(jobs.map(\.originalName))

        var activities = jobs.map { job in
            activity(for: job, collector: collectorByDestination[job.originalName])
        }
        if let collectorState {
            activities.append(contentsOf: collectorState.recordings.values.compactMap {
                recording -> ActivitySnapshot? in
                guard recording.status != .baseline,
                      !jobDestinations.contains(recording.destinationFileName) else {
                    return nil
                }
                return activity(for: recording)
            })
        }
        activities.sort { $0.updatedAt > $1.updatedAt }

        return DashboardSnapshot(
            generatedAt: now,
            collectorInitializedAt: collectorState?.initializedAt,
            collectorUpdatedAt: collectorState?.updatedAt,
            collectorFolderName: collectorFolderName,
            activities: Array(activities.prefix(limit))
        )
    }

    private func activity(
        for job: JobRecord,
        collector: CollectedRecording?
    ) -> ActivitySnapshot {
        ActivitySnapshot(
            id: job.contentHash,
            title: activityTitle(collector: collector, fallback: job.originalName),
            source: collector == nil ? .manual : .voiceMemo,
            stage: activityStage(job.stage),
            createdAt: job.createdAt,
            updatedAt: job.updatedAt,
            notionURL: job.notionPageURL,
            retryHash: job.stage == .failed ? job.contentHash : nil,
            errorMessage: job.lastError?.message,
            retryable: job.stage == .failed
        )
    }

    private func activity(for recording: CollectedRecording) -> ActivitySnapshot {
        ActivitySnapshot(
            id: "collector:\(recording.fileIdentifier)",
            title: activityTitle(collector: recording, fallback: recording.relativePath),
            source: .voiceMemo,
            stage: recording.status == .pending ? .collectionPending : .queued,
            createdAt: recording.firstSeenAt,
            updatedAt: recording.lastSeenAt
        )
    }

    private func activityTitle(
        collector: CollectedRecording?,
        fallback: String
    ) -> String {
        if let displayName = collector?.displayName?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !displayName.isEmpty {
            return displayName
        }
        let name = URL(fileURLWithPath: fallback).deletingPathExtension().lastPathComponent
        return name.isEmpty ? "회의 녹음" : name
    }

    private func activityStage(_ stage: JobStage) -> ActivityStage {
        switch stage {
        case .claimed:
            return .geminiProcessing
        case .geminiResultSaved, .notionCompleted:
            return .notionRegistration
        case .completed:
            return .completed
        case .skipped:
            return .skipped
        case .failed:
            return .failed
        }
    }
}
