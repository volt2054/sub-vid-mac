import SwiftUI
import SubVidCore

struct WaveformScrubberView: View {
    let viewModel: StudioViewModel

    @State private var zoom = 1
    @State private var offset = 0.0
    @State private var drag: CueDrag?
    @State private var isScrubbingPlayhead = false

    private struct CueDrag {
        let cue: Cue
        let edge: Cue.DragEdge
        var preview: Cue
    }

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
                Text(timeLabel)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .controlSize(.small)

            GeometryReader { proxy in
                let snapshot = snapshot()
                Canvas { context, size in
                    draw(snapshot, in: &context, size: size)
                }
                .contentShape(Rectangle())
                .gesture(scrubGesture(width: max(1, proxy.size.width)))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Audio waveform scrubber")
                .accessibilityValue(accessibilityValue)
                .accessibilityHint("Drag to scrub, or use the arrow keys to move the playhead by two seconds.")
                .accessibilityAdjustableAction { direction in
                    let delta: Int = (direction == .increment) ? 2_000 : -2_000
                    viewModel.seek(toMs: viewModel.currentTimeMs + delta)
                }
            }
            .frame(height: 94)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .disabled(viewModel.isTranscribing)
        .onChange(of: viewModel.mediaURL) { _, _ in
            zoom = 1
            offset = 0
            drag = nil
        }
        .onChange(of: duration) { _, _ in
            offset = min(offset, maxOffset)
        }
        .onChange(of: viewModel.currentTimeMs) { _, time in
            if drag == nil && !isScrubbingPlayhead && (Double(time) < offset || Double(time) > offset + span) {
                center(on: time)
            }
        }
    }

    private var timeLabel: String {
        if let cue = drag?.preview {
            return "\(SubtitleCodec.formatCueTime(cue.startMs)) – \(SubtitleCodec.formatCueTime(cue.endMs))"
        }
        return "\(Self.formatTime(viewModel.currentTimeMs)) / \(Self.formatTime(duration))"
    }

    private func center(on time: Int) {
        offset = max(0, min(maxOffset, Double(time) - span / 2))
    }

    private struct Snapshot {
        var peaks: [Float]
        var cues: [Cue]
        var selectedCueID: UUID?
        var currentTimeMs: Int
        var durationMs: Int
    }

    private func snapshot() -> Snapshot {
        Snapshot(
            peaks: viewModel.waveformPeaks,
            cues: viewModel.cues.filter(SubtitleCodec.isValidCue),
            selectedCueID: viewModel.selectedCueID,
            currentTimeMs: viewModel.currentTimeMs,
            durationMs: viewModel.durationMs
        )
    }

    private func draw(_ snapshot: Snapshot, in context: inout GraphicsContext, size: CGSize) {
        let peaks = snapshot.peaks
        if !peaks.isEmpty && snapshot.durationMs > 0 {
            let scale = Double(peaks.count) / Double(snapshot.durationMs)
            for x in 0..<Int(size.width) {
                let start = Int((offset + Double(x) * span / size.width) * scale)
                let end = min(peaks.count, Int(ceil((offset + Double(x + 1) * span / size.width) * scale)))
                guard start < end else { continue }
                let peak = peaks[start..<end].max() ?? 0
                let height = max(1, CGFloat(peak) * 54)
                let rect = CGRect(x: CGFloat(x), y: 29 - height / 2, width: 1, height: height)
                context.fill(Path(rect), with: .color(Color.accentColor.opacity(0.5)))
            }
        }

        for original in snapshot.cues {
            let cue = drag?.cue.id == original.id ? drag?.preview ?? original : original
            let left = position(cue.startMs, width: size.width)
            let right = position(cue.endMs, width: size.width)
            guard right >= 0 && left <= size.width else { continue }
            let selected = cue.id == snapshot.selectedCueID
            let rect = CGRect(x: left, y: 60, width: max(2, right - left - 1), height: 30)
            let color = selected ? Color.accentColor : Color.accentColor.opacity(0.2)
            context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(color))

            if rect.width > 18 {
                var label = context
                label.clip(to: Path(rect.insetBy(dx: 6, dy: 0)))
                let text = Text(cue.text).font(.caption).foregroundColor(selected ? .white : .primary)
                label.draw(text, at: CGPoint(x: left + 6, y: 75), anchor: .leading)
            }
            if selected {
                for x in [left + 1, right - 3] {
                    let handle = CGRect(x: x, y: 65, width: 2, height: 20)
                    context.fill(Path(handle), with: .color(.white))
                }
            }
        }

        let x = position(snapshot.currentTimeMs, width: size.width)
        context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(.red))
    }

    private func position(_ milliseconds: Int, width: CGFloat) -> CGFloat {
        (Double(milliseconds) - offset) * width / span
    }

    private func scrubGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if drag == nil && !isScrubbingPlayhead {
                    let x = value.startLocation.x
                    let hit = viewModel.cues.last { cue in
                        SubtitleCodec.isValidCue(cue) && x >= position(cue.startMs, width: width) - 2
                            && x <= position(cue.endMs, width: width) + 2
                    }
                    if value.startLocation.y >= 58, let cue = hit {
                        viewModel.selectedCueID = cue.id
                        let left = position(cue.startMs, width: width)
                        let right = position(cue.endMs, width: width)
                        let hitWidth = min(7, (right - left) / 3)
                        let edge: Cue.DragEdge = abs(x - left) <= hitWidth ? .start : abs(x - right) <= hitWidth ? .end : .move
                        drag = CueDrag(cue: cue, edge: edge, preview: cue)
                    } else {
                        isScrubbingPlayhead = true
                    }
                }
                if var drag {
                    let delta = Int((value.translation.width * span / width).rounded())
                    drag.preview = drag.cue.dragged(edge: drag.edge, by: delta, durationMs: duration)
                    self.drag = drag
                } else {
                    seek(x: value.location.x, width: width)
                }
            }
            .onEnded { value in
                if let drag {
                    if drag.preview == drag.cue {
                        seek(x: value.location.x, width: width)
                    } else {
                        viewModel.updateTimelineCue(drag.preview)
                    }
                }
                drag = nil
                isScrubbingPlayhead = false
            }
    }

    private func seek(x: CGFloat, width: CGFloat) {
        let target = Int((offset + max(0, min(width, x)) * span / width).rounded())
        viewModel.seek(toMs: target)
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
