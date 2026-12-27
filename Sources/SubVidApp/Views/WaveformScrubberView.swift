import SwiftUI
import SubVidCore

struct WaveformScrubberView: View {
    let viewModel: StudioViewModel

    @State private var zoom = 1
    @State private var offset = 0.0
    @State private var activeHandle: HandleEdge?
    @State private var isScrubbingPlayhead: Bool = false

    private enum HandleEdge: CaseIterable {
        case start
        case end
    }

    private static let handleHitWidth: CGFloat = 12
    private static let minimumSpanMs = 100

    private var duration: Int {
        max(viewModel.durationMs, viewModel.cues.map(\.endMs).max() ?? 0)
    }

    private var span: Double {
        Double(max(1, duration)) / Double(zoom)
    }

    private var maxOffset: Double {
        max(0, Double(duration) - span)
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Picker("Zoom", selection: $zoom) {
                    ForEach([1, 2, 4, 8, 16, 32, 64], id: \.self) { value in
                        Text(value == 1 ? "Fit" : "\(value)×").tag(value)
                    }
                }
                .frame(width: 110)
                .disabled(duration == 0)
                .onChange(of: zoom) { _, _ in
                    center(on: viewModel.currentTimeMs)
                }

                if zoom > 1 {
                    Slider(value: $offset, in: 0...max(1, maxOffset))
                        .accessibilityLabel("Scroll timeline")
                }

                Spacer()
                Text("\(Self.formatTime(viewModel.currentTimeMs)) / \(Self.formatTime(duration))")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .controlSize(.small)

            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let snapshot = snapshot()

                ZStack(alignment: .topTrailing) {
                    Canvas { context, size in
                        draw(snapshot, in: &context, size: size)
                    }
                    .contentShape(Rectangle())
                    .gesture(scrubGesture(width: width))
                }
            }
            .frame(height: 104)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Audio waveform scrubber")
            .accessibilityValue(accessibilityValue)
            .accessibilityHint("Drag to scrub, or use the arrow keys to move the playhead by two seconds.")
            .accessibilityAdjustableAction { direction in
                let delta: Int = (direction == .increment) ? 2_000 : -2_000
                viewModel.seek(toMs: viewModel.currentTimeMs + delta)
            }
        }
        .onChange(of: viewModel.mediaURL) { _, _ in
            zoom = 1
            offset = 0
        }
        .onChange(of: duration) { _, _ in
            offset = min(offset, maxOffset)
        }
        .onChange(of: viewModel.currentTimeMs) { _, time in
            if activeHandle == nil && !isScrubbingPlayhead && (Double(time) < offset || Double(time) > offset + span) {
                center(on: time)
            }
        }
    }

    private func center(on time: Int) {
        offset = max(0, min(maxOffset, Double(time) - span / 2))
    }

    private struct Snapshot {
        var peaks: [Float]
        var cues: [Cue]
        var selectedCue: Cue?
        var activeCueID: UUID?
        var currentTimeMs: Int
        var durationMs: Int
    }

    private func snapshot() -> Snapshot {
        Snapshot(
            peaks: viewModel.waveformPeaks,
            cues: viewModel.cues.filter(SubtitleCodec.isValidCue),
            selectedCue: viewModel.selectedCue.flatMap { SubtitleCodec.isValidCue($0) ? $0 : nil },
            activeCueID: viewModel.activeCue?.id,
            currentTimeMs: viewModel.currentTimeMs,
            durationMs: max(0, viewModel.durationMs)
        )
    }

    private func draw(_ snapshot: Snapshot, in context: inout GraphicsContext, size: CGSize) {
        drawWaveform(snapshot.peaks, in: &context, size: size)
        drawCueSpans(snapshot, in: &context, size: size)
        drawHandles(snapshot, in: &context, size: size)
        drawPlayhead(snapshot, in: &context, size: size)
    }

    private func drawWaveform(_ peaks: [Float], in context: inout GraphicsContext, size: CGSize) {
        guard !peaks.isEmpty else { return }
        let slot = size.width / CGFloat(peaks.count) * CGFloat(zoom)
        let barWidth = max(1, min(6, slot - 1))
        let radius = min(2, barWidth / 2)

        let first = max(0, Int(offset * Double(peaks.count) / Double(max(1, viewModel.durationMs))))
        let last = min(peaks.count, first + Int(size.width / slot) + 2)
        for index in first..<max(first, last) {
            let peak = peaks[index]
            let magnitude = peak.isFinite ? min(1, max(0, peak)) : 0
            let height = max(2, CGFloat(magnitude) * size.height * 0.82)
            let x = CGFloat(index) * slot + (slot - barWidth) / 2 - CGFloat(offset / span) * size.width
            let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
            context.fill(
                Path(roundedRect: rect, cornerRadius: radius),
                with: .color(Color.accentColor.opacity(0.38))
            )
        }
    }

    private func drawCueSpans(_ snapshot: Snapshot, in context: inout GraphicsContext, size: CGSize) {
        for cue in snapshot.cues {
            let rect = spanRect(for: cue, in: size, durationMs: snapshot.durationMs)
            let color: Color
            if cue.id == snapshot.selectedCue?.id {
                color = Color.accentColor.opacity(0.34)
            } else if cue.id == snapshot.activeCueID {
                color = Color.yellow.opacity(0.26)
            } else {
                color = Color.primary.opacity(0.10)
            }
            context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(color))
        }
    }

    private func drawHandles(_ snapshot: Snapshot, in context: inout GraphicsContext, size: CGSize) {
        guard let cue = snapshot.selectedCue else { return }
        let edges: [(HandleEdge, Int)] = [(.start, cue.startMs), (.end, cue.endMs)]
        for (edge, milliseconds) in edges {
            let x = position(for: milliseconds, width: size.width, durationMs: snapshot.durationMs)
            let isDragging = activeHandle == edge
            let width: CGFloat = isDragging ? 4 : 2.5
            let rect = CGRect(x: x - width / 2, y: 0, width: width, height: size.height)
            context.fill(Path(rect), with: .color(isDragging ? Color.accentColor : Color.white))
            context.fill(
                Path(ellipseIn: CGRect(x: x - 4, y: size.height / 2 - 4, width: 8, height: 8)),
                with: .color(isDragging ? Color.accentColor : Color.white)
            )
        }
    }

    private func drawPlayhead(_ snapshot: Snapshot, in context: inout GraphicsContext, size: CGSize) {
        let x = position(for: snapshot.currentTimeMs, width: size.width, durationMs: snapshot.durationMs)
        context.fill(
            Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)),
            with: .color(.red)
        )
    }

    private func spanRect(for cue: Cue, in size: CGSize, durationMs: Int) -> CGRect {
        let start = position(for: cue.startMs, width: size.width, durationMs: durationMs)
        let end = position(for: cue.endMs, width: size.width, durationMs: durationMs)
        let width = max(2, end - start)
        return CGRect(x: start, y: 4, width: width, height: size.height - 8)
    }

    private func position(for milliseconds: Int, width: CGFloat, durationMs: Int) -> CGFloat {
        return (Double(milliseconds) - offset) * width / span
    }

    private func milliseconds(for x: CGFloat, width: CGFloat) -> Int {
        let duration = max(0, viewModel.durationMs)
        guard duration > 0 else { return 0 }
        let ratio = min(1, max(0, Double(x) / Double(width)))
        return Int((offset + ratio * span).rounded())
    }

    private func handleNear(x: CGFloat, width: CGFloat) -> HandleEdge? {
        guard let cue = viewModel.selectedCue, SubtitleCodec.isValidCue(cue) else { return nil }
        let duration = max(0, viewModel.durationMs)
        let start = position(for: cue.startMs, width: width, durationMs: duration)
        let end = position(for: cue.endMs, width: width, durationMs: duration)
        let candidates: [(HandleEdge, CGFloat)] = [(.start, start), (.end, end)]
        return candidates.min(by: { abs($0.1 - x) < abs($1.1 - x) })
            .flatMap { abs($0.1 - x) <= Self.handleHitWidth ? $0.0 : nil }
    }

    private func scrubGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let target = milliseconds(for: value.location.x, width: width)
                if let handle = activeHandle {
                    move(handle, to: target)
                    return
                }
                if !isScrubbingPlayhead {
                    if let handle = handleNear(x: value.location.x, width: width) {
                        activeHandle = handle
                        move(handle, to: target)
                        return
                    }
                    isScrubbingPlayhead = true
                    if let hitCue = viewModel.cues.first(where: {
                        SubtitleCodec.isValidCue($0) && target >= $0.startMs && target <= $0.endMs
                    }) {
                        viewModel.selectedCueID = hitCue.id
                    }
                }
                viewModel.seek(toMs: target)
            }
            .onEnded { _ in
                activeHandle = nil
                isScrubbingPlayhead = false
            }
    }

    private func move(_ edge: HandleEdge, to milliseconds: Int) {
        guard let cue = viewModel.selectedCue else { return }
        let duration = max(0, viewModel.durationMs)
        let clamped = duration > 0 ? min(milliseconds, duration) : max(0, milliseconds)

        switch edge {
        case .start:
            let start = min(clamped, cue.endMs - Self.minimumSpanMs)
            viewModel.updateCueTiming(id: cue.id, startMs: max(0, start), endMs: cue.endMs)
        case .end:
            let end = max(clamped, cue.startMs + Self.minimumSpanMs)
            viewModel.updateCueTiming(id: cue.id, startMs: cue.startMs, endMs: end)
        }
    }

    private var accessibilityValue: String {
        let cueCount = viewModel.cues.count
        let selection = viewModel.selectedCue.map { "Selected cue at \(Self.formatTime($0.startMs))." } ?? "No cue selected."
        return "Playhead at \(Self.formatTime(viewModel.currentTimeMs)) of \(Self.formatTime(viewModel.durationMs)). \(cueCount) cues. \(selection)"
    }

    private static func formatTime(_ milliseconds: Int) -> String {
        let clamped = max(0, milliseconds)
        let totalSeconds = clamped / 1000
        let tenths = (clamped % 1000) / 100
        return String(format: "%02d:%02d.%d", totalSeconds / 60, totalSeconds % 60, tenths)
    }
}

#Preview {
    WaveformScrubberView(viewModel: StudioViewModel())
        .frame(width: 640)
        .padding()
}
