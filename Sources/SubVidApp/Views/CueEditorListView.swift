import SwiftUI
import SubVidCore

struct CueEditorListView: View {
    let viewModel: StudioViewModel

    @State private var showChecks = false
    @State private var showShift = false
    @State private var shiftMs = 0
    @State private var checked: Set<UUID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()

            ScrollViewReader { proxy in
                List {
                    ForEach(viewModel.cues) { cue in
                        CueRow(
                            checked: $checked,
                            cue: cue,
                            viewModel: viewModel,
                            isSelected: cue.id == viewModel.selectedCueID,
                            isActive: cue.id == viewModel.activeCue?.id
                        )
                        .listRowSeparator(.hidden)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            viewModel.selectedCueID = cue.id
                        }
                    }

                    if let volatile = viewModel.volatileText, !volatile.isEmpty {
                        volatilePreviewRow(volatile)
                    }
                }
                .onChange(of: viewModel.selectedCueID) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: showChecks) { _, visible in
                    if !visible, let id = viewModel.selectedCueID {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
            .listStyle(.inset)
            .overlay {
                if viewModel.cues.isEmpty && viewModel.volatileText == nil {
                    emptyState
                }
            }
        }
        .disabled(viewModel.isTranscribing)
        .onChange(of: viewModel.cues.map(\.id)) { _, ids in
            checked.formIntersection(ids)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Cue editor")
        .accessibilityValue("\(viewModel.cues.count) cues")
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Cues (\(viewModel.cues.count))")
                .font(.headline)

            if !viewModel.allCuesValid && !viewModel.cues.isEmpty {
                Label("Invalid cue", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Spacer()

            Button {
                viewModel.undoEdit()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(viewModel.undoStack.isEmpty)
            .help("Undo")
            .accessibilityLabel("Undo")

            Button {
                viewModel.undoEdit(redo: true)
            } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .disabled(viewModel.redoStack.isEmpty)
            .help("Redo")
            .accessibilityLabel("Redo")

            Button("Check") { showChecks = true }
                .disabled(!viewModel.allCuesValid)
                .popover(isPresented: $showChecks) {
                    let issues = SubtitleCodec.checkCues(viewModel.cues)
                    ScrollView {
                        VStack(alignment: .leading) {
                            if issues.isEmpty {
                                Text("No timing or reading speed issues found.")
                            }
                            ForEach(issues, id: \.index) { issue in
                                Button("\(issue.index + 1) · \(issue.message)") {
                                    let cue = viewModel.cues[issue.index]
                                    viewModel.selectedCueID = cue.id
                                    viewModel.seek(toMs: cue.startMs)
                                    showChecks = false
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding()
                    }
                    .frame(width: 340, height: 200)
                }

            Button("Shift") { showShift = true }
                .disabled(!viewModel.allCuesValid)
                .popover(isPresented: $showShift) {
                    VStack {
                        DriftCorrectionView(viewModel: viewModel, showShift: $showShift)
                        Divider()
                        Text(checked.isEmpty ? "All cues" : "\(checked.count) checked cues")
                        TextField("Milliseconds", value: $shiftMs, format: .number)
                        Button("Shift timing (ms)") {
                            viewModel.shiftCues(checked, by: shiftMs)
                            showShift = false
                        }
                        .disabled(shiftMs == 0)
                    }
                    .padding()
                    .frame(width: 280)
                }

            Button {
                viewModel.addCue()
            } label: {
                Label("Add Cue", systemImage: "plus")
                    .labelStyle(.iconOnly)
            }
            .help("Add Cue")
            .accessibilityHint("Adds a cue at the current playhead position.")

            Button(role: .destructive) {
                if let selectedCueID = viewModel.selectedCueID {
                    viewModel.deleteCue(id: selectedCueID)
                }
            } label: {
                Label("Delete Selected", systemImage: "trash")
                    .labelStyle(.iconOnly)
            }
            .help("Delete Selected")
            .disabled(viewModel.selectedCueID == nil)
            .accessibilityHint("Deletes the selected cue.")
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Text("No subtitles yet")
                .font(.callout.weight(.medium))
            Text("Transcribe media or import an SRT/VTT file to populate this list.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    private func volatilePreviewRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text("Listening…")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(text)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .listRowSeparator(.hidden)
        .accessibilityLabel("Streaming transcription preview")
        .accessibilityValue(text)
    }
}

private struct DriftCorrectionView: View {
    let viewModel: StudioViewModel
    @Binding var showShift: Bool
    @State private var correction: [Cue]?
    @State private var message = ""

    var body: some View {
        VStack {
            checkButton
            if !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let correction {
                Button("Apply correction") {
                    viewModel.applyDriftCorrection(correction)
                    showShift = false
                }
            }
        }
        .onChange(of: viewModel.cues) { _, _ in clearPreview() }
        .onChange(of: viewModel.mediaURL) { _, _ in clearPreview() }
    }

    private func clearPreview() {
        correction = nil
        message = ""
    }

    private var checkButton: some View {
        Button("Check drift") {
            clearPreview()
            let cues = viewModel.cues
            guard !viewModel.waveformPeaks.isEmpty else {
                message = "Attach media and wait for the waveform to load."
                return
            }
            guard let next = SubtitleDrift.estimate(
                cues: cues, peaks: viewModel.waveformPeaks, durationMs: viewModel.durationMs
            ) else {
                message = "No reliable match. Try shifting the timing manually."
                return
            }
            guard next != cues else {
                message = "No timing change suggested."
                return
            }
            let order = cues.indices.sorted { cues[$0].startMs < cues[$1].startMs }
            guard let first = order.first, let last = order.last else { return }
            let start = next[first].startMs - cues[first].startMs
            let end = next[last].startMs - cues[last].startMs
            message = String(format: "All %ld cues · First %+ld ms · Last %+ld ms", cues.count, start, end)
            correction = next
        }
    }
}

private struct CueRow: View {
    @Binding var checked: Set<UUID>
    private enum Field {
        case speaker, text, translation
    }
    @FocusState private var editing: Field?
    let cue: Cue
    let viewModel: StudioViewModel
    let isSelected: Bool
    let isActive: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("Select cue", isOn: Binding(
                get: { checked.contains(cue.id) },
                set: { selected in
                    if selected {
                        checked.insert(cue.id)
                    } else {
                        checked.remove(cue.id)
                    }
                }
            ))
            .labelsHidden()

            Button {
                viewModel.selectedCueID = cue.id
                viewModel.seek(toMs: cue.startMs)
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Play cue at \(SubtitleCodec.formatCueTime(cue.startMs))")

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    CueTimeField(milliseconds: cue.startMs) { newValue in
                        viewModel.updateCueTiming(id: cue.id, startMs: newValue, endMs: cue.endMs)
                    }

                    Text("-->")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    CueTimeField(milliseconds: cue.endMs) { newValue in
                        viewModel.updateCueTiming(id: cue.id, startMs: cue.startMs, endMs: newValue)
                    }

                    TextField("Speaker", text: speakerBinding)
                        .focused($editing, equals: .speaker)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                        .accessibilityLabel("Speaker label")

                    if !SubtitleCodec.isValidCue(cue) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .help("Timing must start at or after zero, end after it starts, and include text.")
                            .accessibilityLabel("Invalid cue: check timing and text")
                    }

                    if isActive {
                        Image(systemName: "speaker.wave.2.fill")
                            .foregroundStyle(.tint)
                            .accessibilityLabel("Currently playing")
                    }
                }

                HStack(alignment: .top) {
                    TextField("Cue text", text: textBinding, axis: .vertical)
                        .focused($editing, equals: .text)
                        .accessibilityLabel("Cue text")
                    TextField("Translation", text: Binding(
                        get: { cue.translation ?? "" },
                        set: { viewModel.updateTranslation(id: cue.id, text: $0) }
                    ), axis: .vertical)
                    .focused($editing, equals: .translation)
                    .accessibilityLabel("Translation")
                }
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
            }
        }
        .onChange(of: editing) { _, _ in viewModel.finishEditing() }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
        )
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { cue.text },
            set: { viewModel.updateCueText(id: cue.id, text: $0) }
        )
    }

    private var speakerBinding: Binding<String> {
        Binding(
            get: { cue.speaker ?? "" },
            set: { viewModel.updateCueSpeaker(id: cue.id, speaker: $0) }
        )
    }
}

private struct CueTimeField: View {
    let milliseconds: Int
    let onCommit: (Int) -> Void

    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("00:00:00,000", text: $text)
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: .monospaced))
            .frame(width: 118)
            .focused($isFocused)
            .onSubmit(commit)
            .onAppear { text = SubtitleCodec.formatCueTime(milliseconds) }
            .onChange(of: isFocused) { _, focused in
                if !focused {
                    commit()
                }
            }
            .onChange(of: milliseconds) { _, newValue in
                if !isFocused {
                    text = SubtitleCodec.formatCueTime(newValue)
                }
            }
            .accessibilityLabel("Cue time")
            .accessibilityValue(SubtitleCodec.formatCueTime(milliseconds))
    }

    private func commit() {
        if let parsed = SubtitleCodec.parseCueTime(text) {
            onCommit(parsed)
            text = SubtitleCodec.formatCueTime(parsed)
        } else {
            text = SubtitleCodec.formatCueTime(milliseconds)
        }
    }
}

#Preview {
    CueEditorListView(viewModel: StudioViewModel())
        .frame(width: 640, height: 320)
}
