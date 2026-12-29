import Testing
import SubVidCore

private let cues = [1000, 2500, 4700, 7100, 9900, 11700, 14900, 16900, 20200, 22100].map {
    Cue(startMs: $0, endMs: $0 + 800, text: "Hi")
}
private let duration = 26000

private func recording(offset: Double, rate: Double, bins: Int = duration / 10) -> [Float] {
    var peaks = [Float](repeating: 0, count: bins)
    for cue in cues {
        let start = Int(((Double(cue.startMs) * rate + offset) * Double(bins) / Double(duration)).rounded())
        let end = Int(((Double(cue.endMs) * rate + offset) * Double(bins) / Double(duration)).rounded())
        for index in start..<end { peaks[index] = 1 }
    }
    return peaks
}

@Test func correctsGrowingSubtitleDelay() throws {
    let peaks = recording(offset: 300, rate: 1.01, bins: 48_000)
    let result = try #require(SubtitleDrift.estimate(cues: cues, peaks: peaks, durationMs: duration))
    for (original, corrected) in zip(cues, result) {
        #expect(abs(Double(corrected.startMs) - (Double(original.startMs) * 1.01 + 300)) < 50)
        #expect(corrected.id == original.id)
    }
}

@Test func detectsConstantOffsetAndKeepsAlignedCues() {
    let aligned = recording(offset: 0, rate: 1)
    #expect(SubtitleDrift.estimate(cues: cues, peaks: aligned, durationMs: duration) == cues)
    let early = recording(offset: -300, rate: 1)
    #expect(SubtitleDrift.estimate(cues: cues, peaks: early, durationMs: duration)?.first?.startMs == 700)
}

@Test func rejectsUnclearSubtitleMatches() {
    for level: Float in [0, 1] {
        let peaks = [Float](repeating: level, count: duration / 10)
        #expect(SubtitleDrift.estimate(cues: cues, peaks: peaks, durationMs: duration) == nil)
    }
    let peaks = recording(offset: 0, rate: 1)
    #expect(SubtitleDrift.estimate(cues: Array(cues.prefix(2)), peaks: peaks, durationMs: duration) == nil)
}
