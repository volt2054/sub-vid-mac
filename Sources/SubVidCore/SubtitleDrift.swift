import Foundation

public enum SubtitleDrift {
    private struct Edge {
        let time: Int
        let direction: Double
    }

    public static func estimate(cues: [Cue], peaks: [Float], durationMs: Int) -> [Cue]? {
        guard !peaks.isEmpty, durationMs > 0, cues.allSatisfy(SubtitleCodec.isValidCue) else { return nil }
        var edges: [Edge] = []
        var previousEnd = 0
        for cue in cues.sorted(by: { $0.startMs < $1.startMs }) {
            if cue.startMs - previousEnd >= 200 {
                if previousEnd > 0 { edges.append(Edge(time: previousEnd, direction: -1)) }
                edges.append(Edge(time: cue.startMs, direction: 1))
            }
            previousEnd = max(previousEnd, cue.endMs)
        }
        if previousEnd > 0 { edges.append(Edge(time: previousEnd, direction: -1)) }

        let count = min(20, edges.count / 2)
        guard count >= 4 else { return nil }
        let level = peaks.sorted()[Int(Double(peaks.count) * 0.95)]
        guard level >= 0.001 else { return nil }
        var energy = [0.0]
        for peak in peaks {
            energy.append(energy.last! + min(1, Double(peak) / (Double(level) * 0.25)))
        }

        guard let early = match(edges.prefix(count), energy: energy, durationMs: durationMs),
              let late = match(edges.suffix(count), energy: energy, durationMs: durationMs),
              late.time - early.time >= 5000 else { return nil }
        let drift = Double(late.offset - early.offset) / (late.time - early.time)
        guard abs(drift) <= 0.1 else { return nil }

        func adjust(_ time: Int) -> Int? {
            let corrected = Double(time) + Double(early.offset) + drift * (Double(time) - early.time)
            return Int(exactly: corrected.rounded())
        }

        var corrected = cues
        for index in cues.indices {
            guard let start = adjust(cues[index].startMs), let end = adjust(cues[index].endMs),
                  start >= 0, end > start, end <= durationMs else { return nil }
            corrected[index].startMs = start
            corrected[index].endMs = end
        }
        return corrected
    }

    private static func match(
        _ edges: ArraySlice<Edge>, energy: [Double], durationMs: Int
    ) -> (time: Double, offset: Int)? {
        let bins = energy.count - 1
        let step = max(20, Int(ceil(Double(durationMs) / Double(bins))))
        let radius = max(1, Int((200.0 * Double(bins) / Double(durationMs)).rounded()))
        let limit = 10_000 / step
        guard limit > 0 else { return nil }
        var scores: [Double] = []
        var best = 0

        for shift in -limit...limit {
            var score = 0.0
            for edge in edges {
                let position = (Double(edge.time) + Double(shift * step)) * Double(bins) / Double(durationMs)
                guard position >= Double(radius), position <= Double(bins - radius) else { continue }
                let index = Int(position.rounded())
                let before = energy[index] - energy[index - radius]
                let after = energy[index + radius] - energy[index]
                score += edge.direction * (after - before)
            }
            scores.append(score / Double(edges.count * radius))
            if scores[scores.count - 1] > scores[best] { best = scores.count - 1 }
        }

        // A repeating pattern can give several equally plausible offsets.
        guard scores[best] >= 0.25, best > 0, best < scores.count - 1 else { return nil }
        for index in scores.indices where abs(index - best) * step > 400 {
            if scores[index] > scores[best] - 0.08 { return nil }
        }
        let time = edges.reduce(0.0) { $0 + Double($1.time) } / Double(edges.count)
        return (time, (best - limit) * step)
    }
}
