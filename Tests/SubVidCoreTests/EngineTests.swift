import Foundation
import SubVidCore
@testable import SubVidEngine
import Testing

private func makeCue(startMs: Int, endMs: Int, text: String, speaker: String? = nil) -> Cue {
    Cue(startMs: startMs, endMs: endMs, text: text, speaker: speaker)
}

private let longClipCues: [Cue] = [
    makeCue(startMs: 0, endMs: 2_000, text: "hello world this is the intro"),
    makeCue(startMs: 2_500, endMs: 4_000, text: "still setting the scene"),
    makeCue(startMs: 9_000, endMs: 11_000, text: "now we switch topics here"),
    makeCue(startMs: 11_500, endMs: 13_000, text: "more of the second topic"),
    makeCue(startMs: 25_000, endMs: 27_000, text: "a long pause separates sections"),
    makeCue(startMs: 30_000, endMs: 32_000, text: "the third topic begins"),
    makeCue(startMs: 40_000, endMs: 42_000, text: "final wrap up of everything"),
]

@Test func downsampleComputesPeakMagnitudePerBucket() {
    let samples: [Float] = [0.1, -0.9, 0.2, 0.3, -0.4, 0.05]
    let peaks = WaveformExtractor.downsample(samples: samples, bucketCount: 3)
    #expect(peaks.count == 3)
    #expect(peaks == [0.9, 0.3, 0.4])
}

@Test func downsampleClampsPeaksToOne() {
    let peaks = WaveformExtractor.downsample(samples: [2.0, -3.0], bucketCount: 1)
    #expect(peaks == [1.0])
}

@Test func downsampleHandlesEmptyInputAndInvalidBucketCounts() {
    #expect(WaveformExtractor.downsample(samples: [], bucketCount: 4).isEmpty)
    #expect(WaveformExtractor.downsample(samples: [0.5], bucketCount: 0).isEmpty)
    #expect(WaveformExtractor.downsample(samples: [0.5], bucketCount: -2).isEmpty)
}

@Test func downsampleSupportsMoreBucketsThanSamples() {
    let peaks = WaveformExtractor.downsample(samples: [0.5], bucketCount: 3)
    #expect(peaks.count == 3)
    #expect(peaks.allSatisfy { $0 >= 0 && $0 <= 1 })
}

@Test func fallbackChaptersReturnsEmptyForNoCues() {
    #expect(ChapterGenerator.fallbackChapters(from: []).isEmpty)
    #expect(ChapterGenerator.fallbackChapters(from: [makeCue(startMs: 0, endMs: 0, text: "bad")]).isEmpty)
}

@Test func fallbackChaptersProducesSingleChapterForOneCue() {
    let cues = [makeCue(startMs: 4_000, endMs: 6_000, text: "only one line here")]
    let chapters = ChapterGenerator.fallbackChapters(from: cues)
    #expect(chapters.count == 1)
    #expect(chapters.first?.startMs == 4_000)
    #expect(chapters.first?.title == "Only one line here")
}

@Test func fallbackChaptersStartAtFirstCueAndStayAligned() {
    let chapters = ChapterGenerator.fallbackChapters(from: longClipCues)
    let cueStarts = Set(longClipCues.map(\.startMs))

    #expect(!chapters.isEmpty)
    #expect(chapters.count <= 6)
    #expect(chapters.first?.startMs == longClipCues.first?.startMs)
    #expect(chapters.allSatisfy { cueStarts.contains($0.startMs) })
    #expect(chapters.map(\.startMs) == chapters.map(\.startMs).sorted())

    var seen = Set<Int>()
    for chapter in chapters {
        #expect(seen.insert(chapter.startMs).inserted)
    }
}

@Test func fallbackChaptersLimitShortClipsAndPreferLongPauses() {
    let chapters = ChapterGenerator.fallbackChapters(from: longClipCues)
    #expect(chapters.map(\.startMs) == [0, 25_000, 40_000])
}

@Test func fallbackChaptersUseTranscriptDuration() {
    let cues = (0..<6).map { index in
        let start = 90_000 + index * 5_000
        return makeCue(startMs: start, endMs: start + 4_000, text: "Cue")
    }
    for (duration, expected) in [(29_999, 2), (30_000, 3), (59_999, 3), (60_000, 6)] {
        var transcript = cues
        transcript[5].endMs = 90_000 + duration
        #expect(ChapterGenerator.fallbackChapters(from: transcript).count == expected)
    }
}

@Test func generatedChapterRequiresRealCueAndNonemptyTitle() {
    for index in [-1, longClipCues.count] {
        let item = GeneratedChapterItem(cueIndex: index, title: "Invalid")
        #expect(item.chapter(in: longClipCues) == nil)
    }
    let blank = GeneratedChapterItem(cueIndex: 0, title: "  \n")
    #expect(blank.chapter(in: longClipCues) == nil)

    let item = GeneratedChapterItem(cueIndex: 2, title: "  New topic  ")
    let chapter = item.chapter(in: longClipCues)
    #expect(chapter?.startMs == 9_000)
    #expect(chapter?.title == "New topic")
}

@Test func fallbackChaptersRespectMaxChapterLimit() {
    let chapters = ChapterGenerator.fallbackChapters(from: longClipCues, maxChapters: 2)
    #expect(chapters.count == 2)
}

@Test func fallbackChaptersProduceFewChaptersForShortClips() {
    let cues = [
        makeCue(startMs: 0, endMs: 1_500, text: "quick opening line"),
        makeCue(startMs: 2_000, endMs: 3_500, text: "quick closing line"),
    ]
    let chapters = ChapterGenerator.fallbackChapters(from: cues)
    #expect(chapters.count == 2)
    #expect(chapters.map(\.startMs) == [0, 2_000])
}

@Test func fallbackChaptersIgnoreInvalidCues() {
    let cues = [
        makeCue(startMs: 0, endMs: 1_000, text: "valid first"),
        makeCue(startMs: 5_000, endMs: 4_000, text: "reversed timing"),
        makeCue(startMs: 9_000, endMs: 9_000, text: "zero span"),
        makeCue(startMs: 12_000, endMs: 13_000, text: "valid second"),
    ]
    let chapters = ChapterGenerator.fallbackChapters(from: cues)
    #expect(!chapters.isEmpty)
    #expect(chapters.allSatisfy { $0.startMs == 0 || $0.startMs == 12_000 })
}

@Test func fallbackChapterTitlesAreCleanAndCapitalized() {
    let cues = [
        makeCue(startMs: 0, endMs: 2_000, text: "Ann: hello world, this is great!"),
        makeCue(startMs: 20_000, endMs: 22_000, text: "bob   builds the   final section."),
        makeCue(startMs: 40_000, endMs: 42_000, text: "closing thoughts and wrap up now"),
    ]
    let chapters = ChapterGenerator.fallbackChapters(from: cues)

    #expect(chapters.first?.title == "Hello world this is great")
    for chapter in chapters {
        let words = chapter.title.split(whereSeparator: \.isWhitespace)
        #expect(!words.isEmpty)
        #expect(words.count <= 5)
        #expect(chapter.title == chapter.title.trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(!chapter.title.hasSuffix("."))
        #expect(!chapter.title.hasSuffix("!"))
        #expect(!chapter.title.contains(":"))
    }
}

@Test func fallbackChaptersAreDeterministic() {
    let first = ChapterGenerator.fallbackChapters(from: longClipCues)
    let second = ChapterGenerator.fallbackChapters(from: longClipCues)
    #expect(first.map(\.startMs) == second.map(\.startMs))
    #expect(first.map(\.title) == second.map(\.title))
}

@Test func generatedChaptersAlignToCueTimestamps() {
    let cues = [
        makeCue(startMs: 0, endMs: 1_000, text: "a"),
        makeCue(startMs: 5_000, endMs: 6_000, text: "b"),
        makeCue(startMs: 10_000, endMs: 11_000, text: "c"),
    ]
    let raw = [
        Chapter(startMs: 5_400, title: "  Middle   chapter "),
        Chapter(startMs: 9_800, title: "Late"),
        Chapter(startMs: 0, title: "Intro"),
    ]

    let aligned = ChapterCodec.alignChapters(raw, to: cues)
    #expect(aligned.map(\.startMs) == [0, 5_000, 10_000])
    #expect(aligned.map(\.title) == ["Intro", "Middle chapter", "Late"])
}

@Test func modelAvailabilityDescriptionIsSelfConsistent() async {
    let generator = ChapterGenerator()
    let (available, reason) = await generator.modelAvailabilityDescription()
    if available {
        #expect(reason == nil)
    } else {
        #expect(reason?.isEmpty == false)
    }
}

@Test func generateChaptersAlwaysReturnsAlignedChapters() async {
    let generator = ChapterGenerator()
    let result = await generator.generateChapters(from: longClipCues)

    #expect(!result.chapters.isEmpty)
    #expect(result.elapsedSeconds >= 0)

    let cueStarts = Set(longClipCues.map(\.startMs))
    #expect(result.chapters.allSatisfy { cueStarts.contains($0.startMs) })
    #expect(result.chapters.map(\.startMs) == result.chapters.map(\.startMs).sorted())

    if case .fallback(let reason) = result.source {
        #expect(!reason.isEmpty)
    }
}

@Test func generateChaptersFallsBackForEmptyTranscript() async {
    let generator = ChapterGenerator()
    let result = await generator.generateChapters(from: [])
    #expect(result.chapters.isEmpty)
}

@Test func translationPreservesTimingAndSpeakerLabels() async throws {
    let first = makeCue(startMs: 1_000, endMs: 3_500, text: "Hello world", speaker: "Speaker 1")
    let invalid = makeCue(startMs: 4_000, endMs: 3_000, text: "Bad timing")
    let second = makeCue(startMs: 5_000, endMs: 7_250, text: "Open the editor", speaker: "Speaker 2")

    let translator = SubtitleTranslator()
    let result = try await translator.translate(
        cues: [first, invalid, second],
        from: .en,
        to: .zh
    ) { batch in
        #expect(batch.count == 2)
        return [
            first.id: "  你好世界  ",
            second.id: "打开编辑器",
        ]
    }

    #expect(result.sourceLanguage == .en)
    #expect(result.targetLanguage == .zh)
    #expect(result.elapsedSeconds >= 0)
    #expect(result.cues.count == 2)
    #expect(result.cues[0].id == first.id)
    #expect(result.cues[0].startMs == 1_000)
    #expect(result.cues[0].endMs == 3_500)
    #expect(result.cues[0].speaker == "Speaker 1")
    #expect(result.cues[0].text == "你好世界")
    #expect(result.cues[1].id == second.id)
    #expect(result.cues[1].speaker == "Speaker 2")
    #expect(result.cues[1].text == "打开编辑器")
}

@Test func translationKeepsOriginalTextWhenResponseIsBlankOrMissing() async throws {
    let first = makeCue(startMs: 0, endMs: 1_000, text: "Keep me")
    let second = makeCue(startMs: 1_000, endMs: 2_000, text: "Translate me")

    let translator = SubtitleTranslator()
    let result = try await translator.translate(cues: [first, second], from: .en, to: .zh) { _ in
        [first.id: "   ", second.id: "翻译我"]
    }

    #expect(result.cues[0].text == "Keep me")
    #expect(result.cues[1].text == "翻译我")
}

@Test func translationRejectsEmptyOrInvalidTranscripts() async {
    let translator = SubtitleTranslator()
    await #expect(throws: SubtitleTranslationError.noValidCues) {
        try await translator.translate(
            cues: [makeCue(startMs: 1_000, endMs: 1_000, text: "Zero span")],
            from: .en,
            to: .zh
        ) { _ in [:] }
    }
}

@Test func translationAvailabilityReturnsConsistentStatus() async {
    let translator = SubtitleTranslator()
    let status = await translator.availability(from: .en, to: .zh)
    switch status {
    case .installed:
        break
    case .downloadRequired(let note), .unsupported(let note):
        #expect(!note.isEmpty)
    }
    #expect(SpeechLanguage.en.translationTarget == .zh)
    #expect(SpeechLanguage.zh.translationTarget == .en)
}
