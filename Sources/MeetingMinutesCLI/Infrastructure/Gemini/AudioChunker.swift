import AVFoundation
import Foundation

struct AudioChunk {
    let url: URL
    let format: AudioFormat
    let startSeconds: TimeInterval
    let endSeconds: TimeInterval
}

struct AudioChunkBatch {
    let chunks: [AudioChunk]
    let temporaryDirectory: URL?

    func cleanup(fileManager: FileManager = .default) {
        guard let temporaryDirectory else { return }
        try? fileManager.removeItem(at: temporaryDirectory)
    }
}

struct AudioChunker {
    static let defaultChunkDuration: TimeInterval = 30 * 60

    private let chunkDuration: TimeInterval
    private let fileManager: FileManager

    init(
        chunkDuration: TimeInterval = Self.defaultChunkDuration,
        fileManager: FileManager = .default
    ) {
        self.chunkDuration = chunkDuration
        self.fileManager = fileManager
    }

    func prepare(url: URL, format: AudioFormat) async -> AudioChunkBatch {
        let original = AudioChunk(
            url: url,
            format: format,
            startSeconds: 0,
            endSeconds: 0
        )
        guard chunkDuration > 0 else {
            return AudioChunkBatch(chunks: [original], temporaryDirectory: nil)
        }

        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration),
              duration.isNumeric,
              duration.seconds.isFinite,
              duration.seconds > chunkDuration else {
            return AudioChunkBatch(chunks: [original], temporaryDirectory: nil)
        }

        let ranges = Self.timeRanges(
            duration: duration.seconds,
            chunkDuration: chunkDuration
        )
        let isCompatible = await AVAssetExportSession.compatibility(
            ofExportPreset: AVAssetExportPresetAppleM4A,
            with: asset,
            outputFileType: .m4a
        )
        guard isCompatible else {
            return AudioChunkBatch(chunks: [original], temporaryDirectory: nil)
        }

        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("meeting-minutes-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )

            var chunks: [AudioChunk] = []
            for (index, range) in ranges.enumerated() {
                let outputURL = directory.appendingPathComponent(
                    String(format: "chunk-%03d.m4a", index + 1)
                )
                guard let exporter = AVAssetExportSession(
                    asset: asset,
                    presetName: AVAssetExportPresetAppleM4A
                ) else {
                    throw ProcessingError.invalidFile("음성 파일을 구간으로 나눌 수 없습니다.")
                }
                exporter.outputURL = outputURL
                exporter.outputFileType = .m4a
                exporter.shouldOptimizeForNetworkUse = true
                exporter.timeRange = CMTimeRange(
                    start: CMTime(seconds: range.start, preferredTimescale: 600),
                    duration: CMTime(
                        seconds: range.end - range.start,
                        preferredTimescale: 600
                    )
                )
                try await export(exporter)
                try fileManager.setAttributes(
                    [.posixPermissions: 0o600],
                    ofItemAtPath: outputURL.path
                )
                chunks.append(
                    AudioChunk(
                        url: outputURL,
                        format: AudioFormat(fileExtension: "m4a", mimeType: "audio/m4a"),
                        startSeconds: range.start,
                        endSeconds: range.end
                    )
                )
            }
            return AudioChunkBatch(chunks: chunks, temporaryDirectory: directory)
        } catch {
            try? fileManager.removeItem(at: directory)
            return AudioChunkBatch(chunks: [original], temporaryDirectory: nil)
        }
    }

    static func timeRanges(
        duration: TimeInterval,
        chunkDuration: TimeInterval = defaultChunkDuration
    ) -> [(start: TimeInterval, end: TimeInterval)] {
        guard duration > 0, chunkDuration > 0 else { return [] }
        var ranges: [(start: TimeInterval, end: TimeInterval)] = []
        var start: TimeInterval = 0
        while start < duration {
            let end = min(start + chunkDuration, duration)
            ranges.append((start, end))
            start = end
        }
        return ranges
    }

    private func export(_ exporter: AVAssetExportSession) async throws {
        await withCheckedContinuation { continuation in
            exporter.exportAsynchronously {
                continuation.resume()
            }
        }

        switch exporter.status {
        case .completed:
            return
        case .cancelled:
            throw CancellationError()
        default:
            throw exporter.error
                ?? ProcessingError.invalidFile("음성 파일 구간 내보내기에 실패했습니다.")
        }
    }
}
