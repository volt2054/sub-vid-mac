import AVFoundation
import CoreMedia
import Foundation

public struct WaveformData: Sendable, Equatable {
    public let peaks: [Float]
    public let durationMs: Int

    public init(peaks: [Float], durationMs: Int) {
        self.peaks = peaks
        self.durationMs = durationMs
    }
}

public enum WaveformExtractor {
    public static func downsample(samples: [Float], bucketCount: Int) -> [Float] {
        guard bucketCount > 0, !samples.isEmpty else { return [] }

        var peaks = [Float](repeating: 0, count: bucketCount)
        let bucketSize = Double(samples.count) / Double(bucketCount)

        for index in 0..<bucketCount {
            let rawStart = Double(index) * bucketSize
            let rawEnd = Double(index + 1) * bucketSize
            let start = min(samples.count, max(0, Int(rawStart.rounded(.down))))
            let end = min(samples.count, max(start + 1, Int(rawEnd.rounded(.up))))

            var peak: Float = 0
            var cursor = start
            while cursor < end {
                let magnitude = abs(samples[cursor])
                if magnitude.isFinite && magnitude > peak {
                    peak = magnitude
                }
                cursor += 1
            }

            peaks[index] = min(1, max(0, peak))
        }

        return peaks
    }

    public static func extract(from url: URL, bucketCount: Int = 240) async throws -> WaveformData {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else {
            throw TranscriptionError.noAudioTrack
        }

        let rawDuration = CMTimeGetSeconds(try await asset.load(.duration))
        let durationMs = rawDuration.isFinite ? max(0, Int((rawDuration * 1000.0).rounded())) : 0

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw TranscriptionError.audioReadFailed(error.localizedDescription)
        }

        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16_000.0,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw TranscriptionError.audioReadFailed("unable to attach waveform reader output")
        }
        reader.add(output)
        reader.startReading()

        guard let decodeFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ) else {
            throw TranscriptionError.audioReadFailed("unable to build waveform decode format")
        }

        var samples: [Float] = []

        while let sampleBuffer = output.copyNextSampleBuffer() {
            let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
            guard frameCount > 0 else { continue }
            guard let pcmBuffer = AVAudioPCMBuffer(
                pcmFormat: decodeFormat,
                frameCapacity: AVAudioFrameCount(frameCount)
            ) else { continue }
            pcmBuffer.frameLength = AVAudioFrameCount(frameCount)

            guard SpeechTranscriptionEngine.copyPCMData(from: sampleBuffer, into: pcmBuffer) else {
                throw TranscriptionError.audioReadFailed("unable to copy PCM data from sample buffer")
            }

            if let channel = pcmBuffer.floatChannelData?.pointee {
                samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: frameCount))
            }
        }

        if reader.status == .failed {
            throw TranscriptionError.audioReadFailed(
                reader.error?.localizedDescription ?? "unknown reader failure"
            )
        }

        return WaveformData(
            peaks: downsample(samples: samples, bucketCount: bucketCount),
            durationMs: durationMs
        )
    }
}
