import Darwin
import Foundation

@main
struct MeetingMinutesCommand {
    static func main() async {
        _ = Darwin.umask(0o077)
        var shouldNotifyStartupFailure = true
        do {
            let command = try CommandLineParser().parse(
                arguments: Array(CommandLine.arguments.dropFirst())
            )
            if case .status = command {
                shouldNotifyStartupFailure = false
            }
            if case .help = command {
                print(CommandLineParser.usage)
                Darwin.exit(EXIT_SUCCESS)
            }
            if case .diagnoseVoiceMemos(let storageURL) = command {
                let report = try VoiceMemoSchemaInspector(
                    storageURL: storageURL ?? VoiceMemoStorageLocator.defaultURL()
                ).inspect()
                try writeJSONToStandardOutput(report)
                Darwin.exit(EXIT_SUCCESS)
            }
            let requiresRemoteServices: Bool
            if case .collect = command {
                requiresRemoteServices = false
            } else if case .status = command {
                requiresRemoteServices = false
            } else {
                requiresRemoteServices = true
            }
            let config = try ConfigLoader().load(
                configPath: command.configPath,
                requiresRemoteServices: requiresRemoteServices
            )

            if case .status(let limit, _) = command {
                let report = try DashboardBuilder(
                    stateRoot: config.paths.state,
                    collectorFolderName: config.collector.voiceMemosFolderName
                ).build(limit: limit)
                try writeJSONToStandardOutput(report)
                Darwin.exit(EXIT_SUCCESS)
            }

            let logger = try FileLogger(url: config.paths.log)

            if case .collect = command {
                let baseScanner = VoiceMemoScanner(
                    storageURL: config.collector.voiceMemosStorage
                )
                let scanner: VoiceMemoScanning
                if let folderName = config.collector.voiceMemosFolderName {
                    scanner = FolderScopedVoiceMemoScanner(
                        base: baseScanner,
                        metadata: VoiceMemoFolderMetadataStore(
                            storageRoot: config.collector.voiceMemosMetadataRoot
                        ),
                        folderName: folderName
                    )
                } else {
                    scanner = baseScanner
                }
                let openFileChecker = LsofOpenFileChecker()
                let playabilityChecker = AudioPlayabilityChecker()
                let importer = VoiceMemoImporter(
                    inbox: config.paths.inbox,
                    openFileChecker: openFileChecker,
                    playabilityChecker: playabilityChecker,
                    snapshotProvider: scanner
                )
                let collector = VoiceMemoCollector(
                    scanner: scanner,
                    importer: importer,
                    store: CollectorStateStore(root: config.paths.state),
                    notifier: MacNotifier(),
                    logger: logger
                )
                let succeeded = await collector.run()
                Darwin.exit(succeeded ? EXIT_SUCCESS : EXIT_FAILURE)
            }

            let sessionConfiguration = URLSessionConfiguration.ephemeral
            sessionConfiguration.timeoutIntervalForRequest = config.gemini.requestTimeoutSeconds
            sessionConfiguration.timeoutIntervalForResource = config.gemini.requestTimeoutSeconds
            sessionConfiguration.httpMaximumConnectionsPerHost = 2
            sessionConfiguration.httpAdditionalHeaders = [
                "User-Agent": "MeetingMinutesAutomation/1.0"
            ]
            let session = URLSession(configuration: sessionConfiguration)
            let httpClient = URLSessionHTTPClient(session: session)
            let retryPolicy = RetryPolicy(
                maxAttempts: config.processing.maxRetryAttempts,
                baseDelaySeconds: config.processing.retryBaseDelaySeconds
            )
            let gemini = GeminiClient(
                config: config.gemini,
                httpClient: httpClient,
                retryPolicy: retryPolicy
            )
            let notion = NotionClient(
                config: config.notion,
                requestTimeout: config.notion.requestTimeoutSeconds,
                httpClient: httpClient,
                retryPolicy: retryPolicy
            )
            let coordinator = try ProcessingCoordinator(
                config: config,
                gemini: gemini,
                notion: notion,
                notifier: MacNotifier(),
                logger: logger
            )

            let succeeded: Bool
            switch command {
            case .process(let files, _):
                succeeded = await coordinator.process(files: files)
            case .retryHash(let hash, _):
                succeeded = await coordinator.retry(hash: hash)
            case .retryFailed:
                succeeded = await coordinator.retryFailed()
            case .collect:
                succeeded = true
            case .status:
                succeeded = true
            case .diagnoseVoiceMemos:
                succeeded = true
            case .help:
                succeeded = true
            }

            session.finishTasksAndInvalidate()
            Darwin.exit(succeeded ? EXIT_SUCCESS : EXIT_FAILURE)
        } catch {
            let message = safeStartupMessage(error)
            writeToStandardError(message)
            if shouldNotifyStartupFailure {
                try? MacNotifier().notify(
                    title: "회의록 자동화 시작 실패",
                    message: message
                )
            }
            Darwin.exit(EXIT_FAILURE)
        }
    }

    private static func safeStartupMessage(_ error: Error) -> String {
        if let processingError = error as? ProcessingError {
            return processingError.localizedDescription
        }
        if let localizedError = error as? LocalizedError,
           let description = localizedError.errorDescription {
            return description
        }
        return "회의록 자동화를 시작하지 못했습니다."
    }

    private static func writeJSONToStandardOutput<T: Encodable>(_ value: T) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(value)
        data.append(0x0A)
        try FileHandle.standardOutput.write(contentsOf: data)
    }

    private static func writeToStandardError(_ message: String) {
        guard let data = "\(message)\n".data(using: .utf8) else { return }
        try? FileHandle.standardError.write(contentsOf: data)
    }
}
