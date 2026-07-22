import AVFoundation
import Foundation

protocol AudioPlayabilityChecking {
    func validate(_ url: URL) async throws
}

struct AudioPlayabilityChecker: AudioPlayabilityChecking {
    func validate(_ url: URL) async throws {
        do {
            let asset = AVURLAsset(url: url)
            let isPlayable = try await asset.load(.isPlayable)
            let duration = try await asset.load(.duration)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard isPlayable,
                  duration.seconds.isFinite,
                  duration.seconds > 0,
                  let audioTrack = tracks.first else {
                throw CollectorError.recordingNotReady
            }

            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            guard reader.canAdd(output) else {
                throw CollectorError.recordingNotReady
            }
            reader.add(output)
            guard reader.startReading(), output.copyNextSampleBuffer() != nil else {
                reader.cancelReading()
                throw CollectorError.recordingNotReady
            }
            reader.cancelReading()
        } catch let error as CollectorError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CollectorError.recordingNotReady
        }
    }
}
