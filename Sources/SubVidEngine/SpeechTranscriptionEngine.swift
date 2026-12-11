import AVFoundation
import CoreMedia
import Foundation
import Speech
import SubVidCore

public enum TranscriptionStage: String, Sendable, Equatable {
    case preparingModel
    case downloadingModel
    case transcribing
    case finalizing
    case completed
}

public struct TranscriptionTelemetry: Sendable, Equatable {
    public let elapsedSeconds: Double
    public let backendName: String
    public let localeIdentifier: String
    public let cueCount: Int

    public init(elapsedSeconds: Double, backendName: String, localeIdentifier: String, cueCount: Int) {
        self.elapsedSeconds = elapsedSeconds
        self.backendName = backendName
        self.localeIdentifier = localeIdentifier
        self.cueCount = cueCount
    }
}

public enum TranscriptionEvent: Sendable, Equatable {
    case stage(TranscriptionStage, progress: Double?)
    case partial(cues: [Cue], volatileText: String?)
    case completed(cues: [Cue], telemetry: TranscriptionTelemetry)
}

public enum TranscriptionError: LocalizedError, Sendable, Equatable {
    case speechAnalyzerUnavailable
    case unsupportedLocale(String)
    case noAudioTrack
    case audioReadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .speechAnalyzerUnavailable:
            return "Apple SpeechAnalyzer is unavailable on this Mac."
        case .unsupportedLocale(let identifier):
            return "Speech recognition does not support the locale \(identifier)."
        case .noAudioTrack:
            return "The selected media file has no audio track."
        case .audioReadFailed(let reason):
            return "Failed to read audio samples: \(reason)"
        }
    }
}

public actor SpeechTranscriptionEngine {
    public init() {}

    public nonisolated func transcribe(
        url: URL,
        language: SpeechLanguage
    ) -> AsyncThrowingStream<TranscriptionEvent, Error> {
        AsyncThrowingStream { continuation in
            let worker = Task {
                do {
                    try await Self.run(url: url, language: language) { event in
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                worker.cancel()
            }
        }
    }

    private static func run(
        url: URL,
        language: SpeechLanguage,
        emit: @escaping @Sendable (TranscriptionEvent) -> Void
    ) async throws {
        guard SpeechTranscriber.isAvailable else {
            throw TranscriptionError.speechAnalyzerUnavailable
        }

        emit(.stage(.preparingModel, progress: nil))

        guard let resolvedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) else {
            throw TranscriptionError.unsupportedLocale(language.localeIdentifier)
        }

        let transcriber = SpeechTranscriber(
            locale: resolvedLocale,
            preset: .timeIndexedProgressiveTranscription
        )

        try await ensureModelAssets(for: transcriber, emit: emit)

        guard let targetFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
            ?? AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false)
        else {
            throw TranscriptionError.speechAnalyzerUnavailable
        }

        let analyzer = SpeechAnalyzer(
            modules: [transcriber],
            options: SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .lingering)
        )

        let clock = ContinuousClock()
        let inferenceStart = clock.now
        let (inputStream, inputContinuation) = AsyncStream<AnalyzerInput>.makeStream()

        let resultsTask = Task { () -> [Cue] in
            await collectResults(from: transcriber, emit: emit)
        }
        let feedTask = Task {
            try await feedAudio(
                from: url,
                format: targetFormat,
                into: inputContinuation
            ) { progress in
                emit(.stage(.transcribing, progress: progress))
            }
        }

        do {
            try Task.checkCancellation()
            try await analyzer.start(inputSequence: inputStream)
            try await feedTask.value
            emit(.stage(.finalizing, progress: 1))
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            await analyzer.cancelAndFinishNow()
            feedTask.cancel()
            resultsTask.cancel()
            throw error
        }

        let cues = await resultsTask.value
        let elapsedDuration = clock.now - inferenceStart
        let elapsed = max(
            0,
            Double(elapsedDuration.components.seconds) + Double(elapsedDuration.components.attoseconds) / 1e18
        )

        emit(.stage(.completed, progress: 1))
        emit(.completed(
            cues: cues,
            telemetry: TranscriptionTelemetry(
                elapsedSeconds: elapsed,
                backendName: "Apple SpeechAnalyzer (on-device)",
                localeIdentifier: language.localeIdentifier,
                cueCount: cues.count
            )
        ))
    }

    private static func ensureModelAssets(
        for transcriber: SpeechTranscriber,
        emit: @Sendable (TranscriptionEvent) -> Void
    ) async throws {
        for locale in transcriber.selectedLocales {
            _ = try? await AssetInventory.reserve(locale: locale)
        }
        let status = await AssetInventory.status(forModules: [transcriber])
        switch status {
        case .unsupported:
            throw TranscriptionError.speechAnalyzerUnavailable
        case .downloading, .supported:
            emit(.stage(.downloadingModel, progress: nil))
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
        case .installed:
            break
        @unknown default:
            break
        }
    }

    private static func collectResults(
        from transcriber: SpeechTranscriber,
        emit: @Sendable (TranscriptionEvent) -> Void
    ) async -> [Cue] {
        var cues: [Cue] = []
        var volatile: String?

        do {
            for try await result in transcriber.results {
                try Task.checkCancellation()
                let text = String(result.text.characters)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }

                let startSeconds = CMTimeGetSeconds(result.range.start)
                let endSeconds = CMTimeGetSeconds(CMTimeRangeGetEnd(result.range))
                let startMs = startSeconds.isFinite ? max(0, Int((startSeconds * 1000.0).rounded())) : 0
                let endMs = endSeconds.isFinite
                    ? max(startMs + 100, Int((endSeconds * 1000.0).rounded()))
                    : startMs + 100

                if result.isFinal {
                    cues.append(Cue(startMs: startMs, endMs: endMs, text: text))
                    volatile = nil
                } else {
                    volatile = text
                }

                emit(.partial(cues: cues, volatileText: volatile))
            }
        } catch {
            // Cancellation or analyzer teardown: keep whatever was finalized.
        }

        return cues
    }

    private static func feedAudio(
        from url: URL,
        format: AVAudioFormat,
        into continuation: AsyncStream<AnalyzerInput>.Continuation,
        progress: @Sendable (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else {
            continuation.finish()
            throw TranscriptionError.noAudioTrack
        }

        let durationSeconds = max(0, CMTimeGetSeconds(try await asset.load(.duration)))

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            continuation.finish()
            throw TranscriptionError.audioReadFailed(error.localizedDescription)
        }

        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: linearPCMSettings(for: format)
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            continuation.finish()
            throw TranscriptionError.audioReadFailed("unable to attach audio reader output")
        }
        reader.add(output)
        reader.startReading()

        while !Task.isCancelled {
            guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
            try Task.checkCancellation()

            let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
            guard frameCount > 0 else { continue }
            guard let pcmBuffer = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(frameCount)
            ) else { continue }
            pcmBuffer.frameLength = AVAudioFrameCount(frameCount)

            guard copyPCMData(from: sampleBuffer, into: pcmBuffer) else {
                continuation.finish()
                throw TranscriptionError.audioReadFailed("unable to copy PCM data from sample buffer")
            }

            continuation.yield(AnalyzerInput(buffer: pcmBuffer))

            if durationSeconds > 0 {
                let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                if timestamp.isValid {
                    let ratio = min(1, max(0, CMTimeGetSeconds(timestamp) / durationSeconds))
                    progress(ratio)
                }
            }
        }

        if reader.status == .failed {
            continuation.finish()
            throw TranscriptionError.audioReadFailed(
                reader.error?.localizedDescription ?? "unknown reader failure"
            )
        }

        continuation.finish()
    }

    static func copyPCMData(from sampleBuffer: CMSampleBuffer, into buffer: AVAudioPCMBuffer) -> Bool {
        let frameCount = Int32(buffer.frameLength)
        guard frameCount > 0 else { return false }
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: frameCount,
            into: buffer.mutableAudioBufferList
        )
        return status == noErr
    }

    private static func linearPCMSettings(for format: AVAudioFormat) -> [String: Any] {
        let bitDepth: Int
        let isFloat: Bool
        switch format.commonFormat {
        case .pcmFormatFloat32:
            bitDepth = 32
            isFloat = true
        case .pcmFormatInt32:
            bitDepth = 32
            isFloat = false
        default:
            bitDepth = 16
            isFloat = false
        }

        return [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount),
            AVLinearPCMBitDepthKey: bitDepth,
            AVLinearPCMIsFloatKey: isFloat,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: !format.isInterleaved,
        ]
    }
}
