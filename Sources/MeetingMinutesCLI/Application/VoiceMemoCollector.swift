import Foundation

final class VoiceMemoCollector {
    private let scanner: VoiceMemoScanning
    private let importer: RecordingImporting
    private let store: CollectorStateStore
    private let notifier: NotificationService
    private let logger: FileLogger
    private let processLock: ProcessLock
    private let now: () -> Date
    private let hasher = SHA256Hasher()

    init(
        scanner: VoiceMemoScanning,
        importer: RecordingImporting,
        store: CollectorStateStore,
        notifier: NotificationService,
        logger: FileLogger,
        now: @escaping () -> Date = Date.init
    ) {
        self.scanner = scanner
        self.importer = importer
        self.store = store
        self.notifier = notifier
        self.logger = logger
        self.processLock = ProcessLock(url: store.lockURL)
        self.now = now
    }

    func run() async -> Bool {
        do {
            try store.prepareDirectories()
            try processLock.acquire()
        } catch {
            reportFailure(CollectorError.stateUnavailable)
            return false
        }
        defer { processLock.release() }

        do {
            guard var state = try store.load() else {
                try establishBaseline(from: scanner.baselineScan())
                return true
            }
            let candidates = try scanner.scan()

            var allSucceeded = true
            for candidate in candidates {
                if let existing = state.recordings[candidate.fileIdentifier],
                   existing.status != .pending {
                    if existing.status == .imported {
                        do {
                            try importer.finalizeImport(
                                destinationFileName: existing.destinationFileName
                            )
                        } catch {
                            allSucceeded = false
                            reportFailure(error)
                        }
                    }
                    continue
                }

                let observationDate = now()
                var recording = state.recordings[candidate.fileIdentifier]
                    ?? newPendingRecording(candidate, observedAt: observationDate)
                if state.recordings[candidate.fileIdentifier] != nil {
                    let unchanged = recording.lastSize == candidate.snapshot.size
                        && recording.lastModificationDate == candidate.snapshot.modificationDate
                    recording.stableObservationCount = unchanged
                        ? min(recording.stableObservationCount + 1, 2)
                        : 1
                    recording.lastSize = candidate.snapshot.size
                    recording.lastModificationDate = candidate.snapshot.modificationDate
                    recording.lastSeenAt = observationDate
                    if let displayName = candidate.displayName {
                        recording.displayName = displayName
                    }
                }

                state.recordings[candidate.fileIdentifier] = recording
                state.updatedAt = observationDate
                try store.save(state)

                guard recording.stableObservationCount >= 2,
                      candidate.snapshot.size > 0 else {
                    continue
                }

                do {
                    _ = try await importer.importRecording(
                        candidate,
                        destinationFileName: recording.destinationFileName
                    )
                    recording.status = .imported
                    recording.importedAt = now()
                    recording.lastSeenAt = recording.importedAt ?? observationDate
                    state.recordings[candidate.fileIdentifier] = recording
                    state.updatedAt = recording.lastSeenAt
                    try store.save(state)
                    try importer.finalizeImport(
                        destinationFileName: recording.destinationFileName
                    )
                    logger.log(
                        .info,
                        "음성 메모 수집 완료: \(shortIdentifier(candidate.fileIdentifier))"
                    )
                    try? notifier.notify(
                        title: "음성 메모 수집 완료",
                        message: "새 녹음을 회의록 inbox로 안전하게 복사했습니다."
                    )
                } catch CollectorError.recordingNotReady {
                    logger.log(
                        .info,
                        "음성 메모 수집 대기: \(shortIdentifier(candidate.fileIdentifier))"
                    )
                } catch {
                    allSucceeded = false
                    reportFailure(error)
                }
            }
            return allSucceeded
        } catch {
            reportFailure(error)
            return false
        }
    }

    private func establishBaseline(from candidates: [VoiceMemoCandidate]) throws {
        let initializedAt = now()
        var state = CollectorState(initializedAt: initializedAt)
        for candidate in candidates {
            state.recordings[candidate.fileIdentifier] = CollectedRecording(
                relativePath: candidate.relativePath,
                displayName: candidate.displayName,
                fileIdentifier: candidate.fileIdentifier,
                status: .baseline,
                lastSize: candidate.snapshot.size,
                lastModificationDate: candidate.snapshot.modificationDate,
                stableObservationCount: 0,
                destinationFileName: destinationFileName(for: candidate.fileIdentifier),
                firstSeenAt: initializedAt,
                lastSeenAt: initializedAt,
                importedAt: nil
            )
        }
        try store.save(state)
        logger.log(.info, "음성 메모 기준선 등록: \(candidates.count)개")
    }

    private func newPendingRecording(
        _ candidate: VoiceMemoCandidate,
        observedAt: Date
    ) -> CollectedRecording {
        CollectedRecording(
            relativePath: candidate.relativePath,
            displayName: candidate.displayName,
            fileIdentifier: candidate.fileIdentifier,
            status: .pending,
            lastSize: candidate.snapshot.size,
            lastModificationDate: candidate.snapshot.modificationDate,
            stableObservationCount: 1,
            destinationFileName: destinationFileName(for: candidate.fileIdentifier),
            firstSeenAt: observedAt,
            lastSeenAt: observedAt,
            importedAt: nil
        )
    }

    private func destinationFileName(for identifier: String) -> String {
        let digest = hasher.hash(data: Data(identifier.utf8))
        return "voice-memo-\(digest).m4a"
    }

    private func shortIdentifier(_ identifier: String) -> String {
        String(hasher.hash(data: Data(identifier.utf8)).prefix(12))
    }

    private func reportFailure(_ error: Error) {
        let message: String
        if let localizedError = error as? LocalizedError,
           let description = localizedError.errorDescription {
            message = description
        } else {
            message = "음성 메모 수집 중 오류가 발생했습니다."
        }
        logger.log(.error, message)
        if (error as? CollectorError)?.shouldNotify != false {
            try? notifier.notify(title: "음성 메모 수집 실패", message: message)
        }
    }
}
