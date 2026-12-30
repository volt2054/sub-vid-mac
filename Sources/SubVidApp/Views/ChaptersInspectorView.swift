import Foundation
import SwiftData
import SwiftUI
import SubVidCore
import SubVidEngine

struct ChaptersInspectorView: View {
    @Bindable var viewModel: StudioViewModel
    @Environment(\.modelContext) private var modelContext

    @State private var modelAvailable: Bool?
    @State private var modelReason: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                chaptersSection
                Divider()
                translationSection
                Divider()
                exportSection
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            let generator = ChapterGenerator()
            let info = await generator.modelAvailabilityDescription()
            modelAvailable = info.available
            modelReason = info.reason
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chapters and export inspector")
    }

    private var chaptersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Chapters")
                    .font(.headline)
                Spacer()
                if viewModel.chapterSourceNote == nil {
                    availabilityBadge
                }
            }

            Button {
                Task { await viewModel.generateChapters(modelContext: modelContext) }
            } label: {
                Label(
                    viewModel.isGeneratingChapters ? "Generating…" : "Generate Chapters",
                    systemImage: "sparkles"
                )
                .frame(maxWidth: .infinity)
            }
            .disabled(viewModel.cues.isEmpty || viewModel.isGeneratingChapters)
            .accessibilityHint("Generates chapters from the transcript using on-device Foundation Models or a heuristic fallback.")

            if let note = viewModel.chapterSourceNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Chapter generation source")
                    .accessibilityValue(note)
            }

            if viewModel.chapters.isEmpty {
                Text("No chapters yet. Generate them from the transcript or add one manually.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.chapters) { chapter in
                    chapterRow(chapter)
                }
            }

            Button {
                viewModel.addChapter()
            } label: {
                Label("Add Chapter", systemImage: "plus")
            }
            .accessibilityHint("Adds a chapter at the current playhead position.")

            HStack(spacing: 6) {
                Button("YouTube") {
                    viewModel.prepareChapterExport(format: .youtube)
                }
                .accessibilityLabel("Export YouTube chapters")
                .accessibilityHint("Prepares a YouTube chapters text export.")

                Button("WebVTT") {
                    viewModel.prepareChapterExport(format: .webvtt)
                }
                .accessibilityLabel("Export WebVTT chapters")
                .accessibilityHint("Prepares a WebVTT chapters export.")

                Button("Copy") {
                    viewModel.copyYouTubeChapters()
                }
                .accessibilityLabel("Copy YouTube chapters")
                .accessibilityHint("Copies YouTube chapters to the pasteboard.")
            }
            .controlSize(.small)
            .disabled(viewModel.chapters.isEmpty)
        }
    }

    private var availabilityBadge: some View {
        Group {
            if let modelAvailable {
                Label(
                    modelAvailable ? "Foundation Models ready" : (modelReason ?? "Heuristic fallback"),
                    systemImage: modelAvailable ? "brain.head.profile" : "brain"
                )
                .font(.caption)
                .foregroundStyle(modelAvailable ? Color.green : Color.secondary)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .accessibilityLabel("Chapter generation backend")
        .accessibilityValue(modelAvailable.map { $0 ? "Foundation Models available" : (modelReason ?? "Fallback") } ?? "Checking")
    }

    private func chapterRow(_ chapter: Chapter) -> some View {
        HStack(spacing: 6) {
            Button {
                viewModel.seek(toMs: chapter.startMs)
            } label: {
                Text(ChapterCodec.formatYouTubeTimestamp(chapter.startMs))
                    .font(.system(.caption, design: .monospaced))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Seek to chapter at \(ChapterCodec.formatYouTubeTimestamp(chapter.startMs))")

            TextField("Chapter title", text: titleBinding(for: chapter))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Chapter title")

            Button(role: .destructive) {
                viewModel.deleteChapter(id: chapter.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Delete chapter")
        }
    }

    private func titleBinding(for chapter: Chapter) -> Binding<String> {
        Binding(
            get: { chapter.title },
            set: { viewModel.updateChapterTitle(id: chapter.id, title: $0) }
        )
    }

    private var translationSection: some View {
        let target = viewModel.language.translationTarget
        return VStack(alignment: .leading, spacing: 10) {
            Text("Translation")
                .font(.headline)

            Button {
                Task { await viewModel.translateSubtitles() }
            } label: {
                Label(
                    viewModel.isTranslating ? "Translating…" : "Translate to \(target.displayName)",
                    systemImage: "translate"
                )
                .frame(maxWidth: .infinity)
            }
            .disabled(!viewModel.allCuesValid || viewModel.isTranslating || viewModel.isTranscribing)
            .accessibilityHint("Translates the current subtitles on this Mac while keeping cue timings.")

            if let note = viewModel.translationStatusNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Translation status")
                    .accessibilityValue(note)
            }

            if viewModel.hasTranslation {
                Button("Export bilingual SRT") {
                    viewModel.prepareTranslatedSubtitleExport(format: .srt, bilingual: true)
                }
                .disabled(!viewModel.allCuesValid)
                if viewModel.cues.contains(where: { $0.translation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false }) {
                    Text("Missing translations use the original text.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Show on video", isOn: $viewModel.showTranslatedOverlay)
                    .font(.caption)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(viewModel.translatedCues.prefix(6)) { cue in
                        Button {
                            viewModel.seek(toMs: cue.startMs)
                        } label: {
                            HStack(alignment: .top, spacing: 6) {
                                Text(ChapterCodec.formatYouTubeTimestamp(cue.startMs))
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Text(cue.speaker.map { "\($0): \(cue.text)" } ?? cue.text)
                                    .font(.caption)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    if viewModel.translatedCues.count > 6 {
                        Text("+\(viewModel.translatedCues.count - 6) more cues in export")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.6))
                )

                HStack(spacing: 8) {
                    Button("SRT") { viewModel.prepareTranslatedSubtitleExport(format: .srt) }
                        .accessibilityLabel("Export translated SRT")
                    Button("WebVTT") { viewModel.prepareTranslatedSubtitleExport(format: .vtt) }
                        .accessibilityLabel("Export translated WebVTT")
                    Button("Plain Text") { viewModel.prepareTranslatedSubtitleExport(format: .txt) }
                        .accessibilityLabel("Export translated plain text")
                }
                .controlSize(.small)
            }
        }
    }

    private var exportSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Export & Telemetry")
                .font(.headline)

            Text("Subtitles")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                Button("SRT") { viewModel.prepareSubtitleExport(format: .srt) }
                    .disabled(!viewModel.allCuesValid)
                    .accessibilityHint("Prepares an SRT subtitle export.")
                Button("WebVTT") { viewModel.prepareSubtitleExport(format: .vtt) }
                    .disabled(!viewModel.allCuesValid)
                    .accessibilityHint("Prepares a WebVTT subtitle export.")
                Button("Plain Text") { viewModel.prepareSubtitleExport(format: .txt) }
                    .disabled(viewModel.cues.isEmpty)
                    .accessibilityHint("Prepares a plain text subtitle export.")
            }
            .controlSize(.small)

            Button("Import SRT/VTT…") {
                viewModel.isSubtitleImporterPresented = true
            }
            .accessibilityHint("Opens a file picker to import SRT or WebVTT subtitles.")

            Divider()

            Text("Burned-in video")
                .font(.subheadline.weight(.semibold))

            if viewModel.isExportingVideo {
                HStack(spacing: 8) {
                    if let progress = viewModel.videoExportProgress {
                        ProgressView(value: progress, total: 1)
                            .accessibilityLabel("Video export progress")
                            .accessibilityValue("\(Int(progress * 100)) percent")
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Button("Cancel") {
                        viewModel.cancelVideoExport()
                    }
                    .controlSize(.small)
                }
            } else {
                HStack(spacing: 8) {
                    Button("Export MP4…") { viewModel.exportSubtitledVideo(format: .mp4) }
                        .disabled(!viewModel.canExportVideo)
                        .accessibilityHint("Renders subtitles directly into an MP4 video.")
                    Button("Export MOV…") { viewModel.exportSubtitledVideo(format: .mov) }
                        .disabled(!viewModel.canExportVideo)
                        .accessibilityHint("Renders subtitles directly into a QuickTime movie.")
                }
                .controlSize(.small)

                if !viewModel.hasVideoTrack {
                    Text("Load a video file (MP4 or MOV) to burn subtitles into video.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if viewModel.showTranslatedOverlay && viewModel.hasTranslation {
                    Text("Will burn in the translated subtitles shown on the preview.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let note = viewModel.videoExportNote {
                HStack(spacing: 8) {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if viewModel.lastExportedVideoURL != nil {
                        Button("Reveal") {
                            viewModel.revealExportedVideo()
                        }
                        .controlSize(.mini)
                    }
                }
            }

            Divider()

            Text("Last transcription")
                .font(.subheadline.weight(.semibold))

            if let telemetry = viewModel.telemetry {
                VStack(alignment: .leading, spacing: 2) {
                    Label(telemetry.backendName, systemImage: "waveform")
                        .font(.caption)
                    Text(
                        String(
                            format: "%.2f s · %d cues · %@",
                            telemetry.elapsedSeconds,
                            telemetry.cueCount,
                            telemetry.localeIdentifier
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .accessibilityLabel("Transcription telemetry")
                .accessibilityValue("\(telemetry.backendName), \(telemetry.cueCount) cues")
            } else {
                Text("No transcription has run yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    ChaptersInspectorView(viewModel: StudioViewModel())
        .frame(width: 320, height: 600)
}
