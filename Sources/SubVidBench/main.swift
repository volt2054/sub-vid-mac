import Foundation
import SubVidCore
import SubVidEngine

struct SubVidBench {
    private static let timedRunCount = 3

    static func main() async {
        let argument = CommandLine.arguments.dropFirst().first
        let path = argument ?? "Sources/SubVidApp/Resources/demo.mp3"
        let url = URL(fileURLWithPath: path)

        guard FileManager.default.fileExists(atPath: url.path) else {
            fail("file not found: \(path)")
        }

        print("SubVidBench: \(url.lastPathComponent)")

        do {
            _ = try await run(url: url)
            print("Warm-up run complete.")

            var runs: [(seconds: Double, cues: [Cue])] = []
            for index in 1...timedRunCount {
                let result = try await run(url: url)
                runs.append(result)
                print(String(format: "Run %d: %.2f s", index, result.seconds))
            }

            let sorted = runs.map(\.seconds).sorted()
            let median = sorted[sorted.count / 2]
            let cues = runs.last?.cues ?? []
            let transcript = cues.map(\.text).joined(separator: " ")
            let wordCount = transcript.split(whereSeparator: \.isWhitespace).count

            print(String(format: "Median: %.2f s", median))
            print("Cue count: \(cues.count)")
            print("Word count: \(wordCount)")
            for cue in cues {
                let start = SubtitleCodec.formatCueTime(cue.startMs)
                let end = SubtitleCodec.formatCueTime(cue.endMs)
                print("  [\(start) --> \(end)] \(cue.text)")
            }
            print("Transcript: \(transcript)")
        } catch {
            fail(error.localizedDescription)
        }
    }

    private static func run(url: URL) async throws -> (seconds: Double, cues: [Cue]) {
        let engine = SpeechTranscriptionEngine()
        var cues: [Cue] = []
        var elapsed = 0.0
        var lastStage: TranscriptionStage?

        for try await event in engine.transcribe(url: url, language: .en) {
            switch event {
            case .stage(let stage, _):
                if stage != lastStage {
                    lastStage = stage
                }
            case .partial:
                continue
            case .completed(let completedCues, let telemetry):
                cues = completedCues
                elapsed = telemetry.elapsedSeconds
            }
        }

        return (elapsed, cues)
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("SubVidBench: \(message)\n".utf8))
        exit(1)
    }
}

await SubVidBench.main()
