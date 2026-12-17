import SwiftData
import SwiftUI
import SubVidCore
import UniformTypeIdentifiers

struct StudioRootView: View {
    @Bindable var viewModel: StudioViewModel
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SavedDraft.updatedAt, order: .reverse) private var drafts: [SavedDraft]

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            detail
        }
        .inspector(isPresented: $viewModel.showInspector) {
            ChaptersInspectorView(viewModel: viewModel)
                .inspectorColumnWidth(min: 280, ideal: 320)
        }
        .dropDestination(for: URL.self) { urls, _ in
            viewModel.handleDroppedURLs(urls, modelContext: modelContext)
        }
        .fileImporter(
            isPresented: $viewModel.isMediaImporterPresented,
            allowedContentTypes: [.audio, .movie, .mpeg4Movie],
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result, let url = urls.first {
                viewModel.loadMedia(url: url, modelContext: modelContext)
            }
        }
        .fileImporter(
            isPresented: $viewModel.isSubtitleImporterPresented,
            allowedContentTypes: [TextExportDocument.srtType, TextExportDocument.vttType, .plainText],
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result, let url = urls.first {
                viewModel.importSubtitles(from: url, modelContext: modelContext)
            }
        }
        .fileExporter(
            isPresented: $viewModel.isExporterPresented,
            document: viewModel.exportDocument,
            contentType: viewModel.exportContentType,
            defaultFilename: viewModel.exportFilename
        ) { result in
            if case let .failure(error) = result {
                viewModel.errorMessage = error.localizedDescription
            }
        }
        .onChange(of: viewModel.cues) { _, _ in
            if !viewModel.isTranscribing && viewModel.activeDraftID != nil {
                viewModel.saveCurrentDraft(in: modelContext)
            }
        }
        .onChange(of: viewModel.chapters) { _, _ in
            if !viewModel.isTranscribing && viewModel.activeDraftID != nil {
                viewModel.saveCurrentDraft(in: modelContext)
            }
        }
        .onChange(of: viewModel.language) { _, _ in
            viewModel.clearTranslation()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if viewModel.isTranscribing {
                    Button {
                        viewModel.cancelTranscription()
                    } label: {
                        Label("Cancel Transcription", systemImage: "stop.circle")
                    }
                    .accessibilityHint("Stops the running transcription immediately.")
                } else {
                    Button {
                        viewModel.startTranscription(modelContext: modelContext)
                    } label: {
                        Label("Transcribe", systemImage: "waveform")
                    }
                    .disabled(viewModel.mediaURL == nil)
                    .accessibilityHint("Transcribes the loaded media on this Mac.")
                }

                Button {
                    viewModel.togglePlayPause()
                } label: {
                    Label(viewModel.isPlaying ? "Pause" : "Play", systemImage: viewModel.isPlaying ? "pause.fill" : "play.fill")
                }
                .disabled(viewModel.player == nil)
                .accessibilityHint("Toggles playback of the loaded media.")

                Button {
                    Task { await viewModel.generateChapters(modelContext: modelContext) }
                } label: {
                    Label("Generate Chapters", systemImage: "sparkles")
                }
                .disabled(viewModel.cues.isEmpty || viewModel.isGeneratingChapters)
                .accessibilityHint("Generates chapters from the current transcript.")

                Button {
                    viewModel.showInspector.toggle()
                } label: {
                    Label("Toggle Inspector", systemImage: "sidebar.right")
                }
                .accessibilityHint("Shows or hides the chapters and export inspector.")
            }
        }
    }

    private var sidebar: some View {
        List {
            Section("Quick Actions") {
                Button("Open Media…") {
                    viewModel.isMediaImporterPresented = true
                }
                .accessibilityHint("Opens a file picker for audio or video media.")

                Button("Try English Sample") {
                    viewModel.loadSampleClip(modelContext: modelContext)
                }
                .accessibilityHint("Loads the bundled demo clip and starts transcription.")

                Button("Import Subtitles…") {
                    viewModel.isSubtitleImporterPresented = true
                }
                .accessibilityHint("Opens a file picker for SRT or WebVTT subtitles.")
            }

            Section("Language") {
                Picker("Transcription language", selection: $viewModel.language) {
                    ForEach(SpeechLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Transcription language")
            }

            Section("Saved Drafts") {
                if drafts.isEmpty {
                    Text("No saved drafts yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(drafts) { draft in
                        draftRow(draft)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityLabel("Studio sidebar")
    }

    private func draftRow(_ draft: SavedDraft) -> some View {
        let isActiveDraft = draft.id == viewModel.activeDraftID
        return Button {
            viewModel.loadDraft(draft)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(draft.name)
                        .font(.body.weight(isActiveDraft ? .semibold : .regular))
                        .lineLimit(1)
                    if isActiveDraft {
                        Spacer(minLength: 4)
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                    }
                }
                HStack(spacing: 4) {
                    Text("\(draft.decodedCues().count) cues")
                    Text("·")
                    Text(draft.updatedAt, style: .relative)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Loads this saved draft into the studio.")
        .contextMenu {
            Button("Delete", role: .destructive) {
                viewModel.deleteDraft(draft, in: modelContext)
            }
        }
    }

    private var detail: some View {
        VStack(spacing: 12) {
            PlayerOverlayView(viewModel: viewModel)
            WaveformScrubberView(viewModel: viewModel)

            if let errorMessage = viewModel.errorMessage {
                errorBanner(errorMessage)
            }

            if viewModel.isTranscribing || viewModel.telemetry != nil {
                transcriptionBar
            }

            CueEditorListView(viewModel: viewModel)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer()
            Button {
                viewModel.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss error")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.14))
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Error: \(message)")
    }

    private var transcriptionBar: some View {
        HStack(spacing: 12) {
            if viewModel.isTranscribing {
                if let progress = viewModel.progress {
                    ProgressView(value: progress, total: 1)
                        .frame(maxWidth: 220)
                        .accessibilityLabel("Transcription progress")
                        .accessibilityValue("\(Int(progress * 100)) percent")
                } else {
                    ProgressView()
                        .controlSize(.small)
                }

                Text(stageLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Cancel") {
                    viewModel.cancelTranscription()
                }
                .controlSize(.small)
                .accessibilityHint("Stops the running transcription.")
            } else if let telemetry = viewModel.telemetry {
                Label(
                    "\(telemetry.backendName) · \(String(format: "%.2f", telemetry.elapsedSeconds)) s · \(telemetry.cueCount) cues",
                    systemImage: "checkmark.seal.fill"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Transcription telemetry")
                Spacer()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.7))
        )
    }

    private var stageLabel: String {
        switch viewModel.stage {
        case .preparingModel: return "Preparing speech model…"
        case .downloadingModel: return "Downloading speech assets…"
        case .transcribing: return "Transcribing…"
        case .finalizing: return "Finalizing transcript…"
        case .completed: return "Completed"
        case .none: return "Transcribing…"
        }
    }
}

#Preview {
    StudioRootView(viewModel: StudioViewModel())
        .frame(width: 1100, height: 700)
        .modelContainer(for: SavedDraft.self, inMemory: true)
}
