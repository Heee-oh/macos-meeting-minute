import Foundation

struct JobStore {
    private let root: URL
    private let jobsDirectory: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let hasher = SHA256Hasher()

    init(root: URL, fileManager: FileManager = .default) {
        self.root = root
        self.jobsDirectory = root.appendingPathComponent("jobs", isDirectory: true)
        self.fileManager = fileManager

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    var lockURL: URL { root.appendingPathComponent("processor.lock") }

    func prepareDirectories() throws {
        try createPrivateDirectory(root)
        try createPrivateDirectory(jobsDirectory)
    }

    func loadJob(hash: String) throws -> JobRecord? {
        let url = jobURL(hash: hash)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        do {
            return try decoder.decode(JobRecord.self, from: Data(contentsOf: url))
        } catch {
            throw ProcessingError.stateCorrupted("작업 상태 파일이 손상되었습니다: \(hash)")
        }
    }

    func saveJob(_ job: JobRecord) throws {
        let directory = jobDirectory(hash: job.contentHash)
        try createPrivateDirectory(directory)
        let data = try encoder.encode(job)
        try writePrivate(data, to: jobURL(hash: job.contentHash))
    }

    @discardableResult
    func saveResult(_ result: StoredMeetingResult) throws -> String {
        let directory = jobDirectory(hash: result.contentHash)
        try createPrivateDirectory(directory)
        let data = try encoder.encode(result)
        try writePrivate(data, to: resultURL(hash: result.contentHash))
        return hasher.hash(data: data)
    }

    func loadResult(hash: String, expectedChecksum: String?) throws -> StoredMeetingResult? {
        let url = resultURL(hash: hash)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            if let expectedChecksum, hasher.hash(data: data) != expectedChecksum {
                throw ProcessingError.stateCorrupted("저장된 Gemini 결과의 무결성 검증에 실패했습니다.")
            }
            let result = try decoder.decode(StoredMeetingResult.self, from: data)
            guard result.contentHash == hash else {
                throw ProcessingError.stateCorrupted("저장된 Gemini 결과의 파일 해시가 다릅니다.")
            }
            return result
        } catch let error as ProcessingError {
            throw error
        } catch {
            throw ProcessingError.stateCorrupted("저장된 Gemini 결과를 읽을 수 없습니다.")
        }
    }

    func deleteResult(hash: String) {
        try? fileManager.removeItem(at: resultURL(hash: hash))
    }

    func failedJobs() throws -> [JobRecord] {
        try allJobs().filter { $0.stage == .failed }
            .sorted { $0.updatedAt < $1.updatedAt }
    }

    func allJobs(limit: Int? = nil) throws -> [JobRecord] {
        guard let directories = try? fileManager.contentsOfDirectory(
            at: jobsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let jobs: [JobRecord] = try directories.compactMap { directory -> JobRecord? in
            let hash = directory.lastPathComponent
            guard hash.count == 64 else { return nil }
            return try loadJob(hash: hash)
        }.sorted { $0.updatedAt > $1.updatedAt }
        guard let limit else { return jobs }
        return Array(jobs.prefix(max(0, limit)))
    }

    private func jobDirectory(hash: String) -> URL {
        jobsDirectory.appendingPathComponent(hash, isDirectory: true)
    }

    private func jobURL(hash: String) -> URL {
        jobDirectory(hash: hash).appendingPathComponent("job.json")
    }

    private func resultURL(hash: String) -> URL {
        jobDirectory(hash: hash).appendingPathComponent("minutes.json")
    }

    private func createPrivateDirectory(_ url: URL) throws {
        try fileManager.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private func writePrivate(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
