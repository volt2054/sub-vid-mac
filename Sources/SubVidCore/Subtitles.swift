import Foundation

public struct Cue: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var speaker: String?
    public var translation: String?

    public enum DragEdge {
        case start, end, move
    }

    public func dragged(edge: DragEdge, by delta: Int, durationMs: Int) -> Cue {
        var cue = self
        let length = endMs - startMs
        let minimum = min(100, length)
        switch edge {
        case .start:
            cue.startMs = max(0, min(endMs - minimum, startMs + delta))
        case .end:
            cue.endMs = min(durationMs, max(startMs + minimum, endMs + delta))
        case .move:
            cue.startMs = max(0, min(durationMs - length, startMs + delta))
            cue.endMs = cue.startMs + length
        }
        return cue
    }

    public init(id: UUID = UUID(), startMs: Int, endMs: Int, text: String, speaker: String? = nil) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.speaker = speaker
    }
}

public enum SubtitleFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case srt
    case vtt
    case txt

    public var id: String { rawValue }
    public var fileExtension: String { rawValue }

    public var displayName: String {
        switch self {
        case .srt: return "SRT"
        case .vtt: return "WebVTT"
        case .txt: return "Plain Text"
        }
    }
}

public enum SpeechLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case en
    case zh

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .en: return "English"
        case .zh: return "Mandarin"
        }
    }

    public var localeIdentifier: String {
        switch self {
        case .en: return "en-US"
        case .zh: return "zh-CN"
        }
    }

    public var translationLocaleIdentifier: String {
        switch self {
        case .en: return "en-US"
        case .zh: return "zh-Hans"
        }
    }

    public var translationTarget: SpeechLanguage {
        switch self {
        case .en: return .zh
        case .zh: return .en
        }
    }

    public var locale: Locale { Locale(identifier: localeIdentifier) }
}

public enum SubtitleError: LocalizedError, Equatable, Sendable {
    case missingTiming
    case invalidCue
    case noTimedSubtitles

    public var errorDescription: String? {
        switch self {
        case .missingTiming:
            return "A subtitle block is missing its timing line."
        case .invalidCue:
            return "A subtitle cue is invalid: timing must start at or after zero, end after it starts, and contain text."
        case .noTimedSubtitles:
            return "No timed subtitles were found in the document."
        }
    }
}

public enum SubtitleCodec {
    private static let cueTimePattern = try! NSRegularExpression(
        pattern: #"^(?:(\d+):)?([0-5]\d):([0-5]\d)[,.](\d{3})$"#
    )
    private static let timingPattern = try! NSRegularExpression(
        pattern: #"^(\S+)\s+-->\s+(\S+)"#
    )
    private static let webVTTHeaderPattern = try! NSRegularExpression(
        pattern: #"^WEBVTT(?:\s|$)"#
    )
    private static let whitespacePattern = try! NSRegularExpression(
        pattern: #"\s+"#
    )

    private static let metadataKeywords = ["WEBVTT", "NOTE", "REGION", "STYLE"]

    public static func formatCueTime(_ milliseconds: Int, separator: String = ",") -> String {
        let clamped = max(0, milliseconds)
        let totalSeconds = clamped / 1000
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        let millis = clamped % 1000
        let h = hours < 10 ? "0\(hours)" : "\(hours)"
        let m = minutes < 10 ? "0\(minutes)" : "\(minutes)"
        let s = seconds < 10 ? "0\(seconds)" : "\(seconds)"
        let ms = millis < 10 ? "00\(millis)" : (millis < 100 ? "0\(millis)" : "\(millis)")
        return "\(h):\(m):\(s)\(separator)\(ms)"
    }

    public static func parseCueTime(_ value: String) -> Int? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let groups = captureGroups(cueTimePattern, in: trimmed), groups.count == 4 else {
            return nil
        }
        let hours = Int(groups[0]) ?? 0
        guard let minutes = Int(groups[1]),
              let seconds = Int(groups[2]),
              let millis = Int(groups[3])
        else {
            return nil
        }
        return (hours * 3600 + minutes * 60 + seconds) * 1000 + millis
    }

    public static func isValidCue(_ cue: Cue) -> Bool {
        cue.startMs >= 0
            && cue.endMs > cue.startMs
            && !cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func readSubtitles(_ contents: String) throws -> [Cue] {
        var text = contents
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        text = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else {
            throw SubtitleError.noTimedSubtitles
        }

        let lines = text.components(separatedBy: "\n")
        let isWebVTT = lines.first.map { contains(webVTTHeaderPattern, in: $0) } ?? false

        var cues: [Cue] = []
        for block in blocks(from: lines) {
            guard let first = block.first, !isMetadataBlock(first) else { continue }

            let timingIndex = first.contains("-->") ? 0 : 1
            guard block.count > timingIndex else {
                throw SubtitleError.missingTiming
            }

            let timingLine = block[timingIndex].trimmingCharacters(in: .whitespaces)
            guard let timing = captureGroups(timingPattern, in: timingLine) else {
                throw SubtitleError.missingTiming
            }
            guard let startMs = parseCueTime(timing[0]),
                  let endMs = parseCueTime(timing[1])
            else {
                throw SubtitleError.invalidCue
            }

            var body = block.dropFirst(timingIndex + 1).joined(separator: "\n")
            if isWebVTT {
                body = unescapeWebVTT(body)
            }

            let cue = Cue(startMs: startMs, endMs: endMs, text: body)
            guard isValidCue(cue) else {
                throw SubtitleError.invalidCue
            }
            cues.append(cue)
        }

        guard !cues.isEmpty else {
            throw SubtitleError.noTimedSubtitles
        }
        return cues
    }

    public static func writeSubtitles(_ cues: [Cue], format: SubtitleFormat, bilingual: Bool = false) -> String {
        let rendered: [String] = cues.enumerated().map { index, cue in
            let speaker = (cue.speaker ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let caption = speaker.isEmpty ? cue.text : "\(speaker): \(cue.text)"

            if format == .txt {
                return caption
            }

            var line = collapseWhitespace(caption)
            if bilingual, let translation = cue.translation, !collapseWhitespace(translation).isEmpty {
                line += "\n" + collapseWhitespace(translation)
            }
            let separator = format == .vtt ? "." : ","
            let timing = "\(formatCueTime(cue.startMs, separator: separator)) --> \(formatCueTime(cue.endMs, separator: separator))"

            if format == .vtt {
                return "\(timing)\n\(escapeWebVTT(line))"
            }
            return "\(index + 1)\n\(timing)\n\(line)"
        }

        let joiner = format == .txt ? "\n" : "\n\n"
        let body = rendered.joined(separator: joiner)
        let header = format == .vtt ? "WEBVTT\n\n" : ""
        return header + body + "\n"
    }

    public static func checkCues(_ cues: [Cue]) -> [(index: Int, message: String)] {
        var previousEnd = 0
        var issues: [(index: Int, message: String)] = []
        for (index, cue) in cues.enumerated() where isValidCue(cue) {
            var messages: [String] = []
            let duration = cue.endMs - cue.startMs
            if cue.startMs < previousEnd { messages.append("Overlap or out of order") }
            previousEnd = max(previousEnd, cue.endMs)
            if duration < 500 { messages.append("Under 0.5 s") }
            let count = cue.text.trimmingCharacters(in: .whitespacesAndNewlines).count
            if Double(count) * 1000 > Double(duration) * 20 {
                messages.append("Over 20 characters/s")
            }
            if !messages.isEmpty {
                issues.append((index, messages.joined(separator: " · ")))
            }
        }
        return issues
    }

    public static func activeCue(in cues: [Cue], atMs milliseconds: Int) -> Cue? {
        cues.first { cue in
            isValidCue(cue) && cue.startMs <= milliseconds && milliseconds < cue.endMs
        }
    }

    public static func applyingTranslations(_ translatedByCueID: [UUID: String], to cues: [Cue]) -> [Cue] {
        cues.map { cue in
            guard let translated = translatedByCueID[cue.id]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !translated.isEmpty
            else {
                return cue
            }
            return Cue(
                id: cue.id,
                startMs: cue.startMs,
                endMs: cue.endMs,
                text: translated,
                speaker: cue.speaker
            )
        }
    }

    private static func blocks(from lines: [String]) -> [[String]] {
        var result: [[String]] = []
        var current: [String] = []
        for line in lines {
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if !current.isEmpty {
                    result.append(current)
                    current = []
                }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }

    private static func isMetadataBlock(_ firstLine: String) -> Bool {
        metadataKeywords.contains { keyword in
            firstLine == keyword
                || firstLine.hasPrefix(keyword + " ")
                || firstLine.hasPrefix(keyword + "\t")
        }
    }

    private static func collapseWhitespace(_ value: String) -> String {
        replace(whitespacePattern, in: value, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func escapeWebVTT(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func unescapeWebVTT(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func contains(_ regex: NSRegularExpression, in string: String) -> Bool {
        let range = NSRange(string.startIndex..., in: string)
        return regex.firstMatch(in: string, range: range) != nil
    }

    private static func captureGroups(_ regex: NSRegularExpression, in string: String) -> [String]? {
        let range = NSRange(string.startIndex..., in: string)
        guard let match = regex.firstMatch(in: string, range: range), match.numberOfRanges > 1 else {
            return nil
        }
        var groups: [String] = []
        groups.reserveCapacity(match.numberOfRanges - 1)
        for index in 1..<match.numberOfRanges {
            if let scope = Range(match.range(at: index), in: string) {
                groups.append(String(string[scope]))
            } else {
                groups.append("")
            }
        }
        return groups
    }

    private static func replace(_ regex: NSRegularExpression, in string: String, with template: String) -> String {
        let range = NSRange(string.startIndex..., in: string)
        return regex.stringByReplacingMatches(in: string, range: range, withTemplate: template)
    }
}
