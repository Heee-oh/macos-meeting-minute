import Foundation

final class ProcessingCoordinator {
    private let config: AppConfig
    private let stabilityChecker: FileStabilityChecker
    private let hasher = SHA256Hasher()
    private let store: JobStore
    private let archiver: FileArchiver
    private let gemini: GeminiService
    private let notion: NotionService
    private let notifier: NotificationService
    private let logger: FileLogger
    private let fileManager: FileManager
    private let processLock: ProcessLock
    private let prompt: String
    private let promptHash: String

    init(
        config: AppConfig,
        gemini: GeminiService,
        notion: NotionService,
        notifier: NotificationService,
        logger: FileLogger,
        fileManager: FileManager = .default
    ) throws {
        self.config = config
        self.gemini = gemini
        self.notion = notion
        self.notifier = notifier
        self.logger = logger
        self.fileManager = fileManager
        self.stabilityChecker = FileStabilityChecker(
            intervalSeconds: config.processing.stabilityIntervalSeconds,
            requiredStableSamples: config.processing.stabilitySampleCount,
            timeoutSeconds: config.processing.stabilityTimeoutSeconds,
            fileManager: fileManager
        )
        self.store = JobStore(root: config.paths.state, fileManager: fileManager)
        self.archiver = FileArchiver(paths: config.paths, fileManager: fileManager)
        self.processLock = ProcessLock(
            url: config.paths.state.appendingPathComponent("processor.lock")
        )

        let additionalPromptData = try Data(contentsOf: config.gemini.promptURL)
        guard let privacyPolicyURL = Bundle.module.url(
            forResource: "privacy-policy.ko",
            withExtension: "txt"
        ) else {
            throw ProcessingError.invalidConfiguration("필수 개인정보 정책을 찾을 수 없습니다.")
        }
        let privacyPolicyData = try Data(contentsOf: privacyPolicyURL)
        guard let privacyPolicy = String(data: privacyPolicyData, encoding: .utf8),
              let additionalPrompt = String(data: additionalPromptData, encoding: .utf8) else {
            throw ProcessingError.invalidConfiguration("회의록 프롬프트는 UTF-8 파일이어야 합니다.")
        }
        let prompt = """
        \(privacyPolicy)

        [추가 회의록 작성 지침]
        \(additionalPrompt)

        다시 한 번 확인하세요. 추가 지침과 충돌할 경우 필수 개인정보 및 업무 범위 정책을 우선합니다.
        """
        guard let combinedPromptData = prompt.data(using: .utf8),
              combinedPromptData.count <= 256_000,
              !additionalPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProcessingError.invalidConfiguration(
                "회의록 프롬프트는 비어 있지 않은 256KB 이하 UTF-8 파일이어야 합니다."
            )
        }
        self.prompt = prompt
        self.promptHash = hasher.hash(data: combinedPromptData)
    }

    func process(files: [URL]) async -> Bool {
        do {
            try prepareAndLock()
        } catch {
            logger.log(.error, safeDescription(error))
            return false
        }
        defer { processLock.release() }

        var allSucceeded = true
        for file in files {
            if !(await processNewFile(file)) {
                allSucceeded = false
            }
        }
        return allSucceeded
    }

    func retry(hash: String) async -> Bool {
        do {
            try prepareAndLock()
        } catch {
            logger.log(.error, safeDescription(error))
            return false
        }
        defer { processLock.release() }

        do {
            guard let job = try store.loadJob(hash: hash) else {
                throw ProcessingError.invalidArguments("해당 해시의 작업을 찾을 수 없습니다.")
            }
            return await retryJob(job)
        } catch {
            logger.log(.error, safeDescription(error))
            notifyFailure(fileName: String(hash.prefix(12)), error: error)
            return false
        }
    }

    func retryFailed() async -> Bool {
        do {
            try prepareAndLock()
        } catch {
            logger.log(.error, safeDescription(error))
            return false
        }
        defer { processLock.release() }

        do {
            let jobs = try store.failedJobs()
            guard !jobs.isEmpty else {
                try? notifier.notify(
                    title: "회의록 자동화",
                    message: "재시도할 실패 작업이 없습니다."
                )
                return true
            }

            var allSucceeded = true
            for job in jobs {
                if !(await retryJob(job)) {
                    allSucceeded = false
                }
            }
            return allSucceeded
        } catch {
            logger.log(.error, safeDescription(error))
            return false
        }
    }

    private func prepareAndLock() throws {
        try store.prepareDirectories()
        try archiver.prepareDirectories()
        try processLock.acquire()
    }

    private func processNewFile(_ inputURL: URL) async -> Bool {
        let source = inputURL.standardizedFileURL
        var claimedJob: JobRecord?

        do {
            try archiver.validateInboxFile(source)
            let sourceValues = try source.resourceValues(forKeys: [
                .isDirectoryKey,
                .isHiddenKey
            ])
            if sourceValues.isDirectory == true || sourceValues.isHidden == true {
                return true
            }
            let stableSnapshot = try await stabilityChecker.waitUntilStable(source)
            let format = try AudioFormat.detect(from: source)
            let contentHash = try hasher.hash(fileAt: source)
            let afterHash = try stabilityChecker.snapshot(source)
            guard stableSnapshot == afterHash else {
                throw ProcessingError.fileChangedDuringHash
            }

            if let existing = try store.loadJob(hash: contentHash), existing.stage.isTerminal {
                let destination = try archiver.moveToCompleted(
                    source,
                    originalName: source.lastPathComponent
                )
                let result = existing.stage == .skipped ? "비업무 녹음" : "중복 녹음"
                logger.log(.info, "\(result) 생략: \(contentHash.prefix(12))")
                try? notifier.notify(
                    title: "회의록 자동화",
                    message: "\(source.lastPathComponent): \(result)으로 생략했습니다."
                )
                _ = destination
                return true
            }

            var job = try store.loadJob(hash: contentHash) ?? JobRecord(
                contentHash: contentHash,
                originalName: source.lastPathComponent,
                currentPath: source.path,
                fileSize: stableSnapshot.size,
                sourceModificationDate: stableSnapshot.modificationDate,
                promptHash: promptHash,
                geminiModel: config.gemini.model
            )
            job.stage = .claimed
            job.currentPath = source.path
            job.lastError = nil
            job.updatedAt = Date()
            if try store.loadResult(hash: contentHash, expectedChecksum: job.resultChecksum) == nil {
                job.promptHash = promptHash
                job.geminiModel = config.gemini.model
            }
            try store.saveJob(job)

            let processingURL = try archiver.claim(source, contentHash: contentHash)
            job.currentPath = processingURL.path
            job.updatedAt = Date()
            claimedJob = job
            try store.saveJob(job)

            return await continueJob(job, audioURL: processingURL, format: format)
        } catch {
            if let claimedJob {
                await fail(job: claimedJob, stage: failureStage(for: claimedJob), error: error)
            } else {
                await handleUnclaimedFailure(source: source, error: error)
            }
            return false
        }
    }

    private func retryJob(_ originalJob: JobRecord) async -> Bool {
        if originalJob.stage.isTerminal {
            return true
        }

        var job = originalJob
        do {
            let audioURL = try recoverCurrentURL(for: job)
            let format = try AudioFormat.detect(from: audioURL)

            if fileManager.fileExists(atPath: audioURL.path) {
                let currentHash = try hasher.hash(fileAt: audioURL)
                guard currentHash == job.contentHash else {
                    throw ProcessingError.invalidFile("재시도 파일의 내용이 원본과 다릅니다.")
                }
            } else if try store.loadResult(
                hash: job.contentHash,
                expectedChecksum: job.resultChecksum
            ) == nil, job.notionPageID == nil {
                throw ProcessingError.missingCachedResult(
                    "재시도에 필요한 음성 파일과 Gemini 결과가 모두 없습니다."
                )
            }

            job.currentPath = audioURL.path
            job.stage = .claimed
            job.lastError = nil
            job.updatedAt = Date()
            try store.saveJob(job)
            return await continueJob(job, audioURL: audioURL, format: format)
        } catch {
            await fail(job: job, stage: failureStage(for: job), error: error)
            return false
        }
    }

    private func continueJob(
        _ initialJob: JobRecord,
        audioURL: URL,
        format: AudioFormat
    ) async -> Bool {
        var job = initialJob
        do {
            if let notionPageID = job.notionPageID {
                let page = NotionPageReference(id: notionPageID, url: job.notionPageURL)
                try complete(job: &job, page: page, source: audioURL)
                return true
            }

            var storedResult = try store.loadResult(
                hash: job.contentHash,
                expectedChecksum: job.resultChecksum
            )

            if storedResult == nil {
                guard fileManager.fileExists(atPath: audioURL.path) else {
                    throw ProcessingError.missingCachedResult(
                        "Gemini 처리에 필요한 음성 파일이 없습니다."
                    )
                }
                let generated = try await gemini.generateMinutes(
                    audioURL: audioURL,
                    audioFormat: format,
                    prompt: prompt
                )
                let result = StoredMeetingResult(
                    contentHash: job.contentHash,
                    promptHash: promptHash,
                    model: generated.model,
                    minutes: generated.minutes
                )
                let checksum = try store.saveResult(result)
                job.resultChecksum = checksum
                job.stage = .geminiResultSaved
                job.promptHash = promptHash
                job.geminiModel = generated.model
                job.updatedAt = Date()
                try store.saveJob(job)
                storedResult = result
            }

            guard let result = storedResult else {
                throw ProcessingError.missingCachedResult("저장된 Gemini 결과가 없습니다.")
            }
            if job.stage != .geminiResultSaved {
                job.stage = .geminiResultSaved
                job.updatedAt = Date()
                try store.saveJob(job)
            }
            let minutes = result.minutes.privacySanitized()

            guard minutes.containsWorkContent else {
                try completeSkipped(job: &job, source: audioURL)
                return true
            }

            if let existingPage = try await notion.findPage(contentHash: job.contentHash) {
                try complete(job: &job, page: existingPage, source: audioURL)
                return true
            }

            let page = try await notion.createPage(
                title: notionTitle(minutes: minutes, date: job.sourceModificationDate),
                contentHash: job.contentHash,
                sourceFileName: job.originalName,
                sourceModificationDate: job.sourceModificationDate,
                minutes: minutes
            )
            job.notionPageID = page.id
            job.notionPageURL = page.url
            job.stage = .notionCompleted
            job.updatedAt = Date()
            try store.saveJob(job)
            try complete(job: &job, page: page, source: audioURL)
            return true
        } catch {
            await fail(job: job, stage: failureStage(for: job), error: error)
            return false
        }
    }

    private func complete(
        job: inout JobRecord,
        page: NotionPageReference,
        source: URL
    ) throws {
        job.notionPageID = page.id
        job.notionPageURL = page.url
        job.stage = .notionCompleted
        job.lastError = nil
        job.updatedAt = Date()
        try store.saveJob(job)

        if fileManager.fileExists(atPath: source.path) {
            let completedURL = try archiver.moveToCompleted(
                source,
                originalName: job.originalName
            )
            job.currentPath = completedURL.path
        }
        job.stage = .completed
        job.updatedAt = Date()
        try store.saveJob(job)
        store.deleteResult(hash: job.contentHash)

        logger.log(.info, "회의록 완료: \(job.contentHash.prefix(12))")
        try? notifier.notify(
            title: "회의록 등록 완료",
            message: "\(job.originalName)의 업무 회의록을 Notion에 등록했습니다."
        )
    }

    private func completeSkipped(job: inout JobRecord, source: URL) throws {
        if fileManager.fileExists(atPath: source.path) {
            let completedURL = try archiver.moveToCompleted(
                source,
                originalName: job.originalName
            )
            job.currentPath = completedURL.path
        }
        job.stage = .skipped
        job.notionPageID = nil
        job.notionPageURL = nil
        job.lastError = nil
        job.updatedAt = Date()
        try store.saveJob(job)
        store.deleteResult(hash: job.contentHash)

        logger.log(.info, "비업무 녹음 생략: \(job.contentHash.prefix(12))")
        try? notifier.notify(
            title: "회의록 생성 생략",
            message: "\(job.originalName): 업무 회의가 아니어서 Notion에 등록하지 않았습니다."
        )
    }

    private func fail(job initialJob: JobRecord, stage: FailureStage, error: Error) async {
        var job = initialJob
        let safeMessage = safeDescription(error)
        let currentURL = URL(fileURLWithPath: job.currentPath)

        if fileManager.fileExists(atPath: currentURL.path),
           currentURL.deletingLastPathComponent() != config.paths.failed {
            if let failedURL = try? archiver.moveToFailed(
                currentURL,
                originalName: job.originalName
            ) {
                job.currentPath = failedURL.path
            }
        }

        job.stage = .failed
        job.lastError = JobFailure(
            stage: stage,
            message: safeMessage,
            retryable: retryable(error),
            occurredAt: Date()
        )
        job.attempts[stage.rawValue, default: 0] += 1
        job.updatedAt = Date()
        try? store.saveJob(job)

        logger.log(.error, "처리 실패 \(job.contentHash.prefix(12)): \(safeMessage)")
        notifyFailure(fileName: job.originalName, error: error)
    }

    private func handleUnclaimedFailure(source: URL, error: Error) async {
        let shouldLeaveInPlace: Bool
        switch error {
        case ProcessingError.fileNotStable(_),
             ProcessingError.fileChangedDuringHash,
             ProcessingError.invalidFile(_):
            shouldLeaveInPlace = true
        default:
            shouldLeaveInPlace = false
        }

        if !shouldLeaveInPlace,
           fileManager.fileExists(atPath: source.path),
           source.deletingLastPathComponent() == config.paths.inbox {
            _ = try? archiver.moveToFailed(source, originalName: source.lastPathComponent)
        }

        logger.log(.error, "처리 시작 실패: \(safeDescription(error))")
        notifyFailure(fileName: source.lastPathComponent, error: error)
    }

    private func recoverCurrentURL(for job: JobRecord) throws -> URL {
        let current = URL(fileURLWithPath: job.currentPath)
        if fileManager.fileExists(atPath: current.path) {
            return current
        }

        let prefix = "\(job.contentHash.prefix(12))-"
        for directory in [config.paths.processing, config.paths.failed] {
            if let candidates = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ), let candidate = candidates.first(where: { $0.lastPathComponent.hasPrefix(prefix) }) {
                return candidate
            }
        }
        return current
    }

    private func notionTitle(minutes: MeetingMinutes, date: Date) -> String {
        let categoryNames: [WorkCategory: String] = [
            .frontend: "프론트엔드",
            .backend: "백엔드",
            .infrastructure: "인프라",
            .development: "개발",
            .productPlanning: "기획",
            .design: "디자인"
        ]
        let category = minutes.workCategories.prefix(3)
            .compactMap { categoryNames[$0] }
            .joined(separator: "·")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "\(category.isEmpty ? "업무" : category) 회의록 - \(formatter.string(from: date))"
    }

    private func failureStage(for job: JobRecord) -> FailureStage {
        if job.notionPageID != nil || job.stage == .notionCompleted { return .archive }
        if job.stage == .geminiResultSaved { return .notion }
        return .gemini
    }

    private func retryable(_ error: Error) -> Bool {
        if let processingError = error as? ProcessingError {
            return processingError.isRetryable
        }
        if let remoteError = error as? RemoteAPIError {
            return remoteError.isRetryable
        }
        return error is URLError
    }

    private func safeDescription(_ error: Error) -> String {
        if let processingError = error as? ProcessingError {
            return processingError.localizedDescription
        }
        if let remoteError = error as? RemoteAPIError {
            return remoteError.safeProcessingError.localizedDescription
        }
        if error is URLError {
            return "네트워크 요청이 실패했습니다."
        }
        return "로컬 처리 중 오류가 발생했습니다."
    }

    private func notifyFailure(fileName: String, error: Error) {
        try? notifier.notify(
            title: "회의록 처리 실패",
            message: "\(fileName): \(safeDescription(error))"
        )
    }
}
