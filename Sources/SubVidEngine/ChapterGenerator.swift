import Foundation
import FoundationModels
import SubVidCore

public enum ChapterGenerationSource: Sendable, Equatable {
    case foundationModels
    case fallback(reason: String)
}

public struct ChapterGenerationResult: Sendable, Equatable {
    public let chapters: [Chapter]
    public let source: ChapterGenerationSource
    public let elapsedSeconds: Double

    public init(chapters: [Chapter], source: ChapterGenerationSource, elapsedSeconds: Double) {
        self.chapters = chapters
        self.source = source
        self.elapsedSeconds = elapsedSeconds
    }
}

@Generable(description: "A concise list of video chapters anchored to transcript timestamps.")
struct GeneratedChapterList: Sendable {
    @Guide(description: "Between 2 and 8 chapters in chronological order.")
    var chapters: [GeneratedChapterItem]
}

@Generable(description: "A single chapter marker starting at a specific subtitle cue index.")
struct GeneratedChapterItem: Sendable {
    @Guide(description: "Zero-based index of the subtitle cue where this chapter begins.")
    var cueIndex: Int

    @Guide(description: "Short, factual chapter title in 2 to 6 words.")
    var title: String
}

public actor ChapterGenerator {
    private static let instructions = """
    You are a video chapter editor. Group the transcript into a small number of \
    chronological chapters, each anchored to a real cue index from the transcript. \
    Titles must be factual, specific, and 2 to 6 words long.
    """

    public init() {}

    public func modelAvailabilityDescription() -> (available: Bool, reason: String?) {
        switch SystemLanguageModel.default.availability {
        case .available:
            return (true, nil)
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return (false, "This Mac does not support Apple Intelligence.")
            case .appleIntelligenceNotEnabled:
                return (false, "Apple Intelligence is turned off in System Settings.")
            case .modelNotReady:
                return (false, "The on-device Foundation Models asset is still preparing.")
            @unknown default:
                return (false, "Apple Foundation Models are unavailable on this Mac.")
            }
        @unknown default:
            return (false, "Apple Foundation Models are unavailable on this Mac.")
        }
    }

    public func generateChapters(from cues: [Cue]) async -> ChapterGenerationResult {
        let clock = ContinuousClock()
        let startedAt = clock.now

        let validCues = cues
            .filter(SubtitleCodec.isValidCue)
            .sorted { $0.startMs < $1.startMs }
        guard !validCues.isEmpty else {
            return ChapterGenerationResult(
                chapters: [],
                source: .fallback(reason: "Add subtitles before generating chapters."),
                elapsedSeconds: Self.elapsed(from: startedAt)
            )
        }

        let (available, reason) = modelAvailabilityDescription()
        guard available else {
            return ChapterGenerationResult(
                chapters: Self.fallbackChapters(from: validCues),
                source: .fallback(reason: reason ?? "Apple Foundation Models are unavailable."),
                elapsedSeconds: Self.elapsed(from: startedAt)
            )
        }

        do {
            let session = LanguageModelSession(model: .default, instructions: Self.instructions)
            let response = try await session.respond(
                to: Self.prompt(from: validCues),
                generating: GeneratedChapterList.self
            )

            let mapped: [Chapter] = response.content.chapters.compactMap { item in
                let index = min(max(0, item.cueIndex), validCues.count - 1)
                let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return nil }
                return Chapter(startMs: validCues[index].startMs, title: title)
            }

            let aligned = ChapterCodec.alignChapters(mapped, to: validCues)
            guard !aligned.isEmpty else {
                return ChapterGenerationResult(
                    chapters: Self.fallbackChapters(from: validCues),
                    source: .fallback(reason: "The on-device model returned no usable chapters."),
                    elapsedSeconds: Self.elapsed(from: startedAt)
                )
            }

            return ChapterGenerationResult(
                chapters: aligned,
                source: .foundationModels,
                elapsedSeconds: Self.elapsed(from: startedAt)
            )
        } catch {
            return ChapterGenerationResult(
                chapters: Self.fallbackChapters(from: validCues),
                source: .fallback(reason: error.localizedDescription),
                elapsedSeconds: Self.elapsed(from: startedAt)
            )
        }
    }

    public static func fallbackChapters(from cues: [Cue], maxChapters: Int = 6) -> [Chapter] {
        let valid = cues
            .filter(SubtitleCodec.isValidCue)
            .sorted { $0.startMs < $1.startMs }
        guard let first = valid.first else { return [] }

        let limit = max(1, maxChapters)
        let span = max(0, (valid.last?.startMs ?? first.startMs) - first.startMs)

        let desired: Int
        if valid.count == 1 {
            desired = 1
        } else if span < 30_000 {
            desired = 2
        } else {
            desired = limit
        }
        let count = min(desired, valid.count, limit)
        guard count > 0 else { return [] }

        var boundaries: [Int] = [0]

        let pauses = (1..<valid.count)
            .filter { valid[$0].startMs - valid[$0 - 1].endMs >= 1200 }
            .sorted {
                (valid[$0].startMs - valid[$0 - 1].endMs) > (valid[$1].startMs - valid[$1 - 1].endMs)
            }
        for index in pauses {
            if boundaries.count >= count { break }
            if !boundaries.contains(index) {
                boundaries.append(index)
            }
        }

        var step = 1
        while boundaries.count < count {
            let candidate = min(valid.count - 1, step * valid.count / count)
            if !boundaries.contains(candidate) {
                boundaries.append(candidate)
            }
            step += 1
            if step > valid.count { break }
        }

        let chapters = boundaries
            .sorted()
            .prefix(count)
            .map { index in
                Chapter(startMs: valid[index].startMs, title: chapterTitle(from: valid[index]))
            }

        return ChapterCodec.alignChapters(chapters, to: cues)
    }

    private static func prompt(from cues: [Cue]) -> String {
        let lines = cues.enumerated().map { index, cue in
            "[\(index)] \(SubtitleCodec.formatCueTime(cue.startMs, separator: ".")) \(cue.text)"
        }
        return """
        Group this transcript into chapters. Each chapter must start at one of the cue \
        indices shown in brackets.

        \(lines.joined(separator: "\n"))
        """
    }

    private static func chapterTitle(from cue: Cue) -> String {
        var text = cue.text
        if let colon = text.firstIndex(of: ":") {
            let prefix = text[text.startIndex..<colon]
            if !prefix.isEmpty && !prefix.contains(where: \.isWhitespace) {
                text = String(text[text.index(after: colon)...])
            }
        }

        let punctuation = CharacterSet(charactersIn: ".,;:!?-–—\"'…")
        let words = text
            .split(whereSeparator: \.isWhitespace)
            .prefix(5)
            .map { String($0).trimmingCharacters(in: punctuation) }
            .filter { !$0.isEmpty }
        var title = words.joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let first = title.first {
            title = String(first).uppercased() + title.dropFirst()
        }
        return title.isEmpty ? "Chapter" : title
    }

    private static func elapsed(from start: ContinuousClock.Instant) -> Double {
        let duration = ContinuousClock.now - start
        return max(0, Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18)
    }
}
