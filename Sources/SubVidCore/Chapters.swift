import Foundation

public struct Chapter: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var title: String

    public init(id: UUID = UUID(), startMs: Int, title: String) {
        self.id = id
        self.startMs = startMs
        self.title = title
    }
}

public enum ChapterExportFormat: String, CaseIterable, Identifiable, Sendable {
    case youtube
    case webvtt

    public var id: String { rawValue }
    public var fileExtension: String { self == .youtube ? "txt" : "vtt" }
    public var displayName: String { self == .youtube ? "YouTube Chapters" : "WebVTT Chapters" }
}

public enum ChapterCodec {
    private static let whitespacePattern = try! NSRegularExpression(pattern: #"\s+"#)

    public static func formatYouTubeTimestamp(_ milliseconds: Int) -> String {
        let clamped = max(0, milliseconds)
        let totalSeconds = clamped / 1000
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        let m = minutes < 10 ? "0\(minutes)" : "\(minutes)"
        let s = seconds < 10 ? "0\(seconds)" : "\(seconds)"

        if hours > 0 {
            return "\(hours):\(m):\(s)"
        }
        return "\(m):\(s)"
    }

    public static func isValidChapter(_ chapter: Chapter) -> Bool {
        chapter.startMs >= 0
            && !chapter.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func alignChapters(_ rawChapters: [Chapter], to cues: [Cue]) -> [Chapter] {
        var cleaned: [Chapter] = rawChapters.compactMap { chapter in
            let title = cleanTitle(chapter.title)
            guard !title.isEmpty else { return nil }
            var copy = chapter
            copy.title = title
            return copy
        }

        let validCueStarts = cues.filter(SubtitleCodec.isValidCue).map(\.startMs).sorted()

        if validCueStarts.isEmpty {
            cleaned = cleaned.map { chapter in
                var copy = chapter
                copy.startMs = max(0, chapter.startMs)
                return copy
            }
        } else {
            cleaned = cleaned.map { chapter in
                var copy = chapter
                let target = max(0, chapter.startMs)
                copy.startMs = validCueStarts.min(by: { abs($0 - target) < abs($1 - target) }) ?? target
                return copy
            }
        }

        var result: [Chapter] = []
        var seen = Set<Int>()
        for chapter in cleaned.sorted(by: { $0.startMs < $1.startMs }) where seen.insert(chapter.startMs).inserted {
            result.append(chapter)
        }
        return result
    }

    public static func formatYouTubeChapters(_ chapters: [Chapter]) -> String {
        let sorted = sortedValidChapters(chapters)
        guard !sorted.isEmpty else { return "" }
        let lines = sorted.map { "\(formatYouTubeTimestamp($0.startMs)) \(cleanTitle($0.title))" }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func formatWebVTTChapters(_ chapters: [Chapter], totalDurationMs: Int? = nil) -> String {
        let sorted = sortedValidChapters(chapters)
        guard !sorted.isEmpty else { return "WEBVTT\n" }

        let blocks: [String] = sorted.enumerated().map { index, chapter in
            let startMs = chapter.startMs
            let endMs: Int
            if index + 1 < sorted.count {
                endMs = max(sorted[index + 1].startMs, startMs + 1000)
            } else {
                endMs = max(totalDurationMs ?? (startMs + 5000), startMs + 1000)
            }
            let timing = "\(SubtitleCodec.formatCueTime(startMs, separator: ".")) --> \(SubtitleCodec.formatCueTime(endMs, separator: "."))"
            return "Chapter \(index + 1)\n\(timing)\n\(escapeWebVTT(cleanTitle(chapter.title)))"
        }

        return "WEBVTT\n\n" + blocks.joined(separator: "\n\n") + "\n"
    }

    private static func sortedValidChapters(_ chapters: [Chapter]) -> [Chapter] {
        chapters
            .filter { chapter in
                chapter.startMs >= 0 && !cleanTitle(chapter.title).isEmpty
            }
            .map { chapter in
                var copy = chapter
                copy.title = cleanTitle(chapter.title)
                return copy
            }
            .sorted { $0.startMs < $1.startMs }
    }

    private static func cleanTitle(_ title: String) -> String {
        replace(whitespacePattern, in: title, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func escapeWebVTT(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func replace(_ regex: NSRegularExpression, in string: String, with template: String) -> String {
        let range = NSRange(string.startIndex..., in: string)
        return regex.stringByReplacingMatches(in: string, range: range, withTemplate: template)
    }
}
