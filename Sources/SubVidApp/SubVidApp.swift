import AppKit
import SwiftData
import SwiftUI

@main
struct SubVidApp: App {
    @State private var viewModel: StudioViewModel
    @State private var container: ModelContainer

    @MainActor
    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        _viewModel = State(initialValue: StudioViewModel())
        _container = State(initialValue: try! ModelContainer(for: SavedDraft.self))
        NSApplication.shared.activate()
    }

    var body: some Scene {
        WindowGroup("Sub Vid Studio") {
            StudioRootView(viewModel: viewModel)
                .frame(minWidth: 900, minHeight: 600)
        }
        .modelContainer(container)
        .commands {
            StudioCommands(viewModel: viewModel, container: container)
        }
    }
}

struct StudioCommands: Commands {
    let viewModel: StudioViewModel
    let container: ModelContainer

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Media…") {
                viewModel.isMediaImporterPresented = true
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Try English Sample") {
                viewModel.loadSampleClip(modelContext: container.mainContext)
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Button("Import Subtitles…") {
                viewModel.isSubtitleImporterPresented = true
            }
            .keyboardShortcut("i", modifiers: .command)

            Button("Export SRT…") {
                viewModel.prepareSubtitleExport(format: .srt)
            }
            .keyboardShortcut("e", modifiers: .command)
            .disabled(!viewModel.allCuesValid)

            Button("Export Subtitled MP4…") {
                viewModel.exportSubtitledVideo(format: .mp4)
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(!viewModel.canExportVideo)
        }

        CommandGroup(after: .sidebar) {
            Button("Play or Pause") {
                viewModel.togglePlayPause()
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(viewModel.player == nil)

            Button("Previous Cue") {
                viewModel.jumpToPreviousCue()
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(viewModel.cues.isEmpty)

            Button("Next Cue") {
                viewModel.jumpToNextCue()
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(viewModel.cues.isEmpty)
        }

        CommandMenu("Transcription") {
            Button("Transcribe") {
                viewModel.startTranscription(modelContext: container.mainContext)
            }
            .keyboardShortcut("t", modifiers: .command)
            .disabled(viewModel.mediaURL == nil || viewModel.isTranscribing)

            Button("Cancel Transcription") {
                viewModel.cancelTranscription()
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(!viewModel.isTranscribing)

            Button("Generate Chapters") {
                Task { await viewModel.generateChapters(modelContext: container.mainContext) }
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(viewModel.cues.isEmpty || viewModel.isGeneratingChapters)

            Button("Translate to \(viewModel.language.translationTarget.displayName)") {
                Task { await viewModel.translateSubtitles() }
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(!viewModel.allCuesValid || viewModel.isTranslating)

            Button("Toggle Inspector") {
                viewModel.showInspector.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
        }
    }
}
