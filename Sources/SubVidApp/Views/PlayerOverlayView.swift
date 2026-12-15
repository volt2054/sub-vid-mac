import AVFoundation
import AVKit
import SwiftData
import SwiftUI
import SubVidCore

// Bridge AVPlayerView directly instead of SwiftUI's VideoPlayer to avoid an _AVKit_SwiftUI metadata crash on macOS 27.2.
private struct NativeAVPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}

struct PlayerOverlayView: View {
    @Environment(\.modelContext) private var modelContext
    let viewModel: StudioViewModel

    var body: some View {
        ZStack {
            if let player = viewModel.player {
                NativeAVPlayerView(player: player)
                    .accessibilityLabel("Playback preview")
                    .accessibilityValue(playbackDescription)
            } else {
                emptyState
            }

            if let cue = viewModel.activeDisplayCue {
                subtitleOverlay(for: cue)
            }
        }
        .frame(minHeight: 240, maxHeight: .infinity)
        .background(Color.black.opacity(0.92))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Video player")
        .accessibilityValue(playbackDescription)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "film.stack")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)

            Text("Drop an audio or video file here")
                .font(.title3.weight(.semibold))

            Text("Open an audio or video file to transcribe subtitles and chapters on this Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)

            HStack(spacing: 12) {
                Button("Open Media…") {
                    viewModel.isMediaImporterPresented = true
                }

                Button("Try English Sample") {
                    viewModel.loadSampleClip(modelContext: modelContext)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func subtitleOverlay(for cue: Cue) -> some View {
        VStack(spacing: 6) {
            if let speaker = cue.speaker?.trimmingCharacters(in: .whitespacesAndNewlines),
               !speaker.isEmpty {
                Text(speaker)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
            }

            Text(cue.text)
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.76))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                        )
                )
                .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
        }
        .frame(maxWidth: 720)
        .padding(.horizontal, 24)
        .padding(.bottom, 58)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
        .accessibilityLabel("Active subtitle")
        .accessibilityValue(cue.speaker.map { "\($0): \(cue.text)" } ?? cue.text)
    }

    private var playbackDescription: String {
        guard viewModel.mediaURL != nil else { return "No media loaded" }
        let name = viewModel.mediaURL?.deletingPathExtension().lastPathComponent ?? "media"
        let state = viewModel.isPlaying ? "playing" : "paused"
        return "\(name), \(state)"
    }
}

#Preview {
    PlayerOverlayView(viewModel: StudioViewModel())
        .frame(width: 640, height: 320)
        .padding()
}
