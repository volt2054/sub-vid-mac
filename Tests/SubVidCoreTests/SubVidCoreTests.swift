import Foundation
import Testing

@testable import SubVidCore

@Test func formatCueTimePadsAndClamps() {
    #expect(SubtitleCodec.formatCueTime(0) == "00:00:00,000")
    #expect(SubtitleCodec.formatCueTime(-25_000) == "00:00:00,000")
    #expect(SubtitleCodec.formatCueTime(1_000) == "00:00:01,000")
    #expect(SubtitleCodec.formatCueTime(65_500) == "00:01:05,500")
    #expect(SubtitleCodec.formatCueTime(3_661_500) == "01:01:01,500")
    #expect(SubtitleCodec.formatCueTime(360_000_000) == "100:00:00,000")
    #expect(SubtitleCodec.formatCueTime(1_500, separator: ".") == "00:00:01.500")
}

@Test func parseCueTimeHandlesHoursMinutesAndSeparators() {
    #expect(SubtitleCodec.parseCueTime("00:00:00,000") == 0)
    #expect(SubtitleCodec.parseCueTime("00:00:01.250") == 1_250)
    #expect(SubtitleCodec.parseCueTime("  01:02:03,456  ") == 3_723_456)
    #expect(SubtitleCodec.parseCueTime("12:34:56,789") == 45_296_789)
    // Hours are unbounded in the reference grammar.
    #expect(SubtitleCodec.parseCueTime("60:00:00,000") == 216_000_000)
}

@Test func parseCueTimeRejectsMalformedValues() {
    #expect(SubtitleCodec.parseCueTime("") == nil)
    #expect(SubtitleCodec.parseCueTime("hello") == nil)
    #expect(SubtitleCodec.parseCueTime("00:00:01") == nil)
    #expect(SubtitleCodec.parseCueTime("00:60:00,000") == nil)
    #expect(SubtitleCodec.parseCueTime("00:00:60,000") == nil)
    #expect(SubtitleCodec.parseCueTime("00:00:01,5") == nil)
}

@Test func isValidCueEnforcesTimingAndText() {
    #expect(SubtitleCodec.isValidCue(Cue(startMs: 0, endMs: 1, text: "Hi")))
    #expect(!SubtitleCodec.isValidCue(Cue(startMs: -1, endMs: 1, text: "Hi")))
    #expect(!SubtitleCodec.isValidCue(Cue(startMs: 5, endMs: 5, text: "Hi")))
    #expect(!SubtitleCodec.isValidCue(Cue(startMs: 5, endMs: 1, text: "Hi")))
    #expect(!SubtitleCodec.isValidCue(Cue(startMs: 0, endMs: 1, text: "   \n ")))
}

@Test func readsSRTWithMultipleCues() throws {
    let srt = """
    1
    00:00:00,000 --> 00:00:02,000
    Hello world

    2
    00:00:02,500 --> 00:00:04,000
    Second line
    """

    let cues = try SubtitleCodec.readSubtitles(srt)
    #expect(cues.count == 2)
    #expect(cues[0].startMs == 0)
    #expect(cues[0].endMs == 2_000)
    #expect(cues[0].text == "Hello world")
    #expect(cues[1].startMs == 2_500)
    #expect(cues[1].text == "Second line")
}

@Test func readsWebVTTIgnoringMetadataBlocksAndCueSettings() throws {
    let vtt = """
    WEBVTT

    NOTE a comment

    STYLE
    ::cue { color: white; }

    REGION
    id:bottom

    00:00:01.000 --> 00:00:03.000 align:start size:50%
    First cue

    00:00:03.000 --> 00:00:05.000
    Second cue
    """

    let cues = try SubtitleCodec.readSubtitles(vtt)
    #expect(cues.count == 2)
    #expect(cues[0].startMs == 1_000)
    #expect(cues[0].endMs == 3_000)
    #expect(cues[0].text == "First cue")
    #expect(cues[1].text == "Second cue")
}

@Test func readsBOMAndCRLFLineEndings() throws {
    let contents = "\u{FEFF}1\r\n00:00:00,000 --> 00:00:01,000\r\nCRLF text\r\n\r\n2\r\n00:00:01,000 --> 00:00:02,000\r\nMore text\r\n"
    let cues = try SubtitleCodec.readSubtitles(contents)
    #expect(cues.count == 2)
    #expect(cues[0].text == "CRLF text")
    #expect(cues[1].text == "More text")
}

@Test func unescapesWebVTTEntitiesInOrder() throws {
    let vtt = """
    WEBVTT

    00:00:00.000 --> 00:00:01.000
    a &amp; b &lt;i&gt; and &amp;lt;
    """

    let cues = try SubtitleCodec.readSubtitles(vtt)
    #expect(cues[0].text == "a & b <i> and &lt;")
}

@Test func throwsMissingTimingForPlainBlocks() {
    #expect(throws: SubtitleError.missingTiming) {
        _ = try SubtitleCodec.readSubtitles("just some text\nwith no timing")
    }
}

@Test func throwsNoTimedSubtitlesForEmptyInput() {
    #expect(throws: SubtitleError.noTimedSubtitles) {
        _ = try SubtitleCodec.readSubtitles("   \n\n  ")
    }
    #expect(throws: SubtitleError.noTimedSubtitles) {
        _ = try SubtitleCodec.readSubtitles("")
    }
}

@Test func throwsInvalidCueWhenTimingIsReversed() {
    #expect(throws: SubtitleError.invalidCue) {
        _ = try SubtitleCodec.readSubtitles("00:00:05,000 --> 00:00:02,000\nBackwards")
    }
}

@Test func throwsInvalidCueWhenTextIsEmpty() {
    #expect(throws: SubtitleError.invalidCue) {
        _ = try SubtitleCodec.readSubtitles("1\n00:00:00,000 --> 00:00:01,000\n   \n")
    }
}

@Test func writesSRTWithSequentialIndex() {
    let cues = [
        Cue(startMs: 0, endMs: 2_000, text: "Hello world"),
        Cue(startMs: 2_500, endMs: 4_000, text: "Second line"),
    ]

    let srt = SubtitleCodec.writeSubtitles(cues, format: .srt)
    #expect(srt == """
    1
    00:00:00,000 --> 00:00:02,000
    Hello world

    2
    00:00:02,500 --> 00:00:04,000
    Second line

    """)
}

@Test func writesWebVTTHeaderAndEscapesEntities() {
    let cues = [Cue(startMs: 0, endMs: 1_000, text: "a & b <c>")]
    let vtt = SubtitleCodec.writeSubtitles(cues, format: .vtt)
    #expect(vtt == "WEBVTT\n\n00:00:00.000 --> 00:00:01.000\na &amp; b &lt;c&gt;\n")
}

@Test func writesPlainTextWithSpeakerPrefix() {
    let cues = [
        Cue(startMs: 0, endMs: 1_000, text: "Hello", speaker: "Ann"),
        Cue(startMs: 1_000, endMs: 2_000, text: "Hi", speaker: "   "),
    ]

    let txt = SubtitleCodec.writeSubtitles(cues, format: .txt)
    #expect(txt == "Ann: Hello\nHi\n")
}

@Test func collapsesWhitespaceInTimedFormats() {
    let cues = [Cue(startMs: 0, endMs: 1_000, text: "  many\n\tspaces   here  ")]
    let srt = SubtitleCodec.writeSubtitles(cues, format: .srt)
    #expect(srt == "1\n00:00:00,000 --> 00:00:01,000\nmany spaces here\n")
}

@Test func srtRoundTripPreservesCues() throws {
    let original = [
        Cue(startMs: 0, endMs: 2_000, text: "Hello world"),
        Cue(startMs: 2_500, endMs: 4_000, text: "Second line"),
    ]

    let parsed = try SubtitleCodec.readSubtitles(SubtitleCodec.writeSubtitles(original, format: .srt))
    #expect(parsed.count == original.count)
    #expect(parsed.map(\.startMs) == original.map(\.startMs))
    #expect(parsed.map(\.endMs) == original.map(\.endMs))
    #expect(parsed.map(\.text) == original.map(\.text))
}

@Test func webVTTRoundTripPreservesEntities() throws {
    let original = [Cue(startMs: 1_000, endMs: 3_000, text: "a & b <c> &lt;")]
    let vtt = SubtitleCodec.writeSubtitles(original, format: .vtt)
    let parsed = try SubtitleCodec.readSubtitles(vtt)
    #expect(parsed.count == 1)
    #expect(parsed[0].text == original[0].text)
    #expect(parsed[0].startMs == 1_000)
}

@Test func activeCueReturnsCoveringCue() {
    let cues = [
        Cue(startMs: 0, endMs: 1_000, text: "One"),
        Cue(startMs: 1_000, endMs: 2_000, text: "Two"),
    ]

    #expect(SubtitleCodec.activeCue(in: cues, atMs: 0)?.text == "One")
    #expect(SubtitleCodec.activeCue(in: cues, atMs: 999)?.text == "One")
    #expect(SubtitleCodec.activeCue(in: cues, atMs: 1_000)?.text == "Two")
    #expect(SubtitleCodec.activeCue(in: cues, atMs: 2_000) == nil)
    #expect(SubtitleCodec.activeCue(in: cues, atMs: -5) == nil)
    #expect(SubtitleCodec.activeCue(in: [], atMs: 0) == nil)
}

@Test func activeCueSkipsInvalidCues() {
    let cues = [
        Cue(startMs: 0, endMs: 0, text: "Broken"),
        Cue(startMs: 0, endMs: 1_000, text: "Good"),
    ]
    #expect(SubtitleCodec.activeCue(in: cues, atMs: 500)?.text == "Good")
}

@Test func formatYouTubeTimestampFormatsBothShapes() {
    #expect(ChapterCodec.formatYouTubeTimestamp(-1) == "00:00")
    #expect(ChapterCodec.formatYouTubeTimestamp(0) == "00:00")
    #expect(ChapterCodec.formatYouTubeTimestamp(1_250) == "00:01")
    #expect(ChapterCodec.formatYouTubeTimestamp(83_000) == "01:23")
    #expect(ChapterCodec.formatYouTubeTimestamp(3_725_000) == "1:02:05")
}

@Test func isValidChapterRequiresTimestampAndTitle() {
    #expect(ChapterCodec.isValidChapter(Chapter(startMs: 0, title: "Intro")))
    #expect(!ChapterCodec.isValidChapter(Chapter(startMs: -1, title: "Intro")))
    #expect(!ChapterCodec.isValidChapter(Chapter(startMs: 0, title: "   ")))
}

@Test func alignChaptersSnapsToCueTimestampsAndDedupes() {
    let cues = [
        Cue(startMs: 0, endMs: 1_000, text: "a"),
        Cue(startMs: 5_000, endMs: 6_000, text: "b"),
        Cue(startMs: 10_000, endMs: 11_000, text: "c"),
    ]
    let raw = [
        Chapter(startMs: 5_100, title: "  Middle   chapter "),
        Chapter(startMs: 9_900, title: "Late"),
        Chapter(startMs: 0, title: "Intro"),
        Chapter(startMs: 10_050, title: "Duplicate"),
        Chapter(startMs: 20_000, title: "   "),
    ]

    let aligned = ChapterCodec.alignChapters(raw, to: cues)
    #expect(aligned.map(\.startMs) == [0, 5_000, 10_000])
    #expect(aligned.map(\.title) == ["Intro", "Middle chapter", "Late"])
}

@Test func alignChaptersWithoutCuesSortsAndClamps() {
    let raw = [
        Chapter(startMs: 9_000, title: "Second"),
        Chapter(startMs: -4_000, title: "First"),
        Chapter(startMs: 9_000, title: "Duplicate"),
    ]

    let aligned = ChapterCodec.alignChapters(raw, to: [])
    #expect(aligned.map(\.startMs) == [0, 9_000])
    #expect(aligned.map(\.title) == ["First", "Second"])
}

@Test func formatYouTubeChaptersSortsAndTrimsTitles() {
    let chapters = [
        Chapter(startMs: 65_000, title: "Main   section"),
        Chapter(startMs: 0, title: "Intro"),
        Chapter(startMs: 10_000, title: "  "),
    ]

    #expect(ChapterCodec.formatYouTubeChapters(chapters) == "00:00 Intro\n01:05 Main section\n")
    #expect(ChapterCodec.formatYouTubeChapters([]) == "")
}

@Test func formatWebVTTChaptersSpansToNextChapter() {
    let chapters = [
        Chapter(startMs: 0, title: "Intro"),
        Chapter(startMs: 16_143, title: "Main & <fun>"),
    ]

    let vtt = ChapterCodec.formatWebVTTChapters(chapters, totalDurationMs: 30_000)
    #expect(vtt == """
    WEBVTT

    Chapter 1
    00:00:00.000 --> 00:00:16.143
    Intro

    Chapter 2
    00:00:16.143 --> 00:00:30.000
    Main &amp; &lt;fun&gt;

    """)
}

@Test func formatWebVTTChaptersDefaultsFinalSpanAndEmptyCase() {
    let chapters = [Chapter(startMs: 4_000, title: "Only")]
    #expect(
        ChapterCodec.formatWebVTTChapters(chapters)
            == "WEBVTT\n\nChapter 1\n00:00:04.000 --> 00:00:09.000\nOnly\n"
    )
    #expect(ChapterCodec.formatWebVTTChapters([]) == "WEBVTT\n")
}

@Test func chapterExportFormatMetadata() {
    #expect(ChapterExportFormat.youtube.fileExtension == "txt")
    #expect(ChapterExportFormat.webvtt.fileExtension == "vtt")
    #expect(ChapterExportFormat.youtube.displayName == "YouTube Chapters")
    #expect(ChapterExportFormat.webvtt.displayName == "WebVTT Chapters")
    #expect(SubtitleFormat.srt.fileExtension == "srt")
    #expect(SubtitleFormat.vtt.displayName == "WebVTT")
    #expect(SubtitleFormat.txt.displayName == "Plain Text")
    #expect(SpeechLanguage.zh.localeIdentifier == "zh-CN")
    #expect(SpeechLanguage.en.locale.identifier == "en-US")
}

@Test func bilingualExportKeepsBothLinesAndSpeaker() {
    var cue = Cue(startMs: 0, endMs: 1000, text: "Hello", speaker: "A")
    cue.translation = "你好"
    #expect(SubtitleCodec.writeSubtitles([cue], format: .srt, bilingual: true).contains("A: Hello\n你好\n"))
    #expect(!SubtitleCodec.writeSubtitles([cue], format: .srt).contains("你好"))
}

@Test func checksShortAndFastCuesAgainstLatestEndTime() {
    let issues = SubtitleCodec.checkCues([
        Cue(startMs: 0, endMs: 3000, text: "One"),
        Cue(startMs: 1000, endMs: 1200, text: "Hello"),
        Cue(startMs: 2000, endMs: 3000, text: "Two")
    ])
    #expect(issues.map(\.index) == [1, 2])
    #expect(issues.first?.message == "Overlap or out of order · Under 0.5 s · Over 20 characters/s")
    #expect(issues.last?.message == "Overlap or out of order")
}

@Test func draggingCueKeepsDurationAtTimelineBoundaries() {
    let cue = Cue(startMs: 1000, endMs: 2500, text: "Hello")
    let first = cue.dragged(edge: .move, by: -2000, durationMs: 5000)
    let last = cue.dragged(edge: .move, by: 4000, durationMs: 5000)
    #expect(first.startMs == 0 && first.endMs == 1500)
    #expect(last.startMs == 3500 && last.endMs == 5000)
}

@Test func draggingEdgesPreservesShortCuesAndClampsEndTime() {
    let cue = Cue(startMs: 1000, endMs: 1050, text: "Hi")
    #expect(cue.dragged(edge: .start, by: 100, durationMs: 2000) == cue)
    #expect(cue.dragged(edge: .end, by: 2000, durationMs: 2000).endMs == 2000)
}
