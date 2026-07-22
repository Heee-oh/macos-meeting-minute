import Foundation

struct FileStabilityChecker {
    let intervalSeconds: TimeInterval
    let requiredStableSamples: Int
    let timeoutSeconds: TimeInterval
    private let fileManager: FileManager

    init(
        intervalSeconds: TimeInterval,
        requiredStableSamples: Int,
        timeoutSeconds: TimeInterval,
        fileManager: FileManager = .default
    ) {
        self.intervalSeconds = intervalSeconds
        self.requiredStableSamples = requiredStableSamples
        self.timeoutSeconds = timeoutSeconds
        self.fileManager = fileManager
    }

    func waitUntilStable(_ url: URL) async throws -> FileSnapshot {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var previous: FileSnapshot?
        var stableSamples = 0

        while Date() < deadline {
            let current = try snapshot(url)

            if current.size > 0 && current == previous {
                stableSamples += 1
            } else {
                stableSamples = 1
            }

            if stableSamples >= requiredStableSamples {
                let handle = try FileHandle(forReadingFrom: url)
                try handle.close()
                return current
            }

            previous = current
            let nanoseconds = UInt64(max(intervalSeconds, 0.01) * 1_000_000_000)
            try await Task.sleep(nanoseconds: nanoseconds)
        }

        throw ProcessingError.fileNotStable(
            "파일 복사가 제한 시간 내 완료되지 않았습니다."
        )
    }

    func snapshot(_ url: URL) throws -> FileSnapshot {
        guard fileManager.fileExists(atPath: url.path) else {
            throw ProcessingError.invalidFile("파일을 찾을 수 없습니다.")
        }

        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .contentModificationDateKey
        ])

        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw ProcessingError.invalidFile("일반 음성 파일만 처리할 수 있습니다.")
        }
        guard let fileSize = values.fileSize,
              let modificationDate = values.contentModificationDate else {
            throw ProcessingError.invalidFile("파일 메타데이터를 읽을 수 없습니다.")
        }

        return FileSnapshot(size: Int64(fileSize), modificationDate: modificationDate)
    }
}
