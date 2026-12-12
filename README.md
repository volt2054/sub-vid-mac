# Sub Vid for macOS

Sub Vid for macOS turns audio and video into editable subtitles and chapter markers natively on Apple Silicon. It is the SwiftUI companion to [Sub Vid](https://github.com/volt2054/sub-vid) ([open the web app](https://sub-vid.pages.dev/)). Recordings, transcripts, and chapters stay on your Mac.

## What you can do

- Transcribe English or Mandarin on-device with Apple's `SpeechAnalyzer`. Choose **Try English Sample** (`Cmd+Shift+O`) to run the included 16-second clip with two synthetic voices.
- Watch synced subtitles over `AVKit` `AVPlayerView` while scrubbing a SwiftUI `Canvas` waveform. Click anywhere on the waveform to seek, click a cue span to select it, or drag the start and end handles to adjust cue timing.
- Drop audio, video, SRT, or WebVTT files onto the window, or use the file picker (`Cmd+O` / `Cmd+I`). Edit cue times, speaker labels, and text inline with live validation. Drafts persist locally with SwiftData.
- Generate editable chapter titles anchored to validated cue timestamps using Apple's on-device `FoundationModels` (`Cmd+Shift+G`), with a deterministic pause-and-interval fallback when Apple Intelligence is unavailable.
- Export subtitles as SRT (`Cmd+E`), WebVTT, or plain text (byte-compatible with `sub-vid`), and export or copy chapters for YouTube descriptions or WebVTT chapter tracks.
- Navigate with native macOS menu commands (`Cmd+Return` to play or pause, `Cmd+[` and `Cmd+]` to jump between cues, `Cmd+T` to transcribe, `Cmd+.` to cancel, `Cmd+Option+I` to toggle the inspector) and VoiceOver labels, hints, and adjustable waveform scrubbing.

## Run locally

Requires macOS 26 or later on Apple Silicon and Swift 6.2+ (Xcode 26+).

```sh
swift run SubVidApp
```

Run the Swift Testing suite or reproduce the sample benchmark:

```sh
swift test
swift run -c release SubVidBench
```

Any audio or video format supported by `AVFoundation` (such as MP3, M4A, WAV, MP4, and MOV) can be decoded directly. If a speech recognition locale asset is not yet installed on the Mac, `AssetInventory` downloads and installs it before inference starts. Drafts store subtitle cues, chapters, language, and file references in SwiftData.

## How it works

```mermaid
flowchart LR
  A[Audio or video file] --> B[AVAssetReader PCM decode]
  B --> C[SpeechAnalyzer on-device]
  B --> D[Waveform peak extractor]
  C --> E[AsyncThrowingStream cues]
  D --> F[SwiftUI Canvas scrubber]
  E --> G[Studio cue editor and VideoPlayer]
  G --> H[SwiftData drafts and SRT/VTT export]
  G --> I[FoundationModels @Generable chapters]
  I --> J[YouTube and WebVTT chapters]
```

`SpeechTranscriptionEngine` is a Swift `actor` that decodes the media's audio track into Linear PCM buffers matching `SpeechAnalyzer.bestAvailableAudioFormat`, streams them into `SpeechTranscriber` off the main thread, and yields stage updates, volatile previews, finalized cues, and `ContinuousClock` elapsed-time telemetry over an `AsyncThrowingStream`. Cancelling during transcription cancels the task and calls `analyzer.cancelAndFinishNow()`.

`WaveformExtractor` decodes mono float samples into normalized peak buckets rendered in a SwiftUI `Canvas` alongside clickable cue regions and draggable edge handles.

`ChapterGenerator` checks `SystemLanguageModel.default.availability` and prompts a `LanguageModelSession` for `@Generable` structured chapter items referencing real cue indices, then aligns and deduplicates timestamps through `ChapterCodec.alignChapters`. If Apple Intelligence is turned off, unsupported, or not ready, it falls back to deterministic silence-gap and interval segmentation and reports the reason in the inspector.

## Sample benchmark

The benchmark uses the same included 16-second `demo.mp3` clip (`48` reference words, ignoring case and punctuation). On this Apple M5 Pro (macOS ARM64), `SubVidBench` ran once to warm up and three times for timing from the start of `SpeechAnalyzer` inference to completed cues. The web app rows are the reference measurements from [Sub Vid](https://github.com/volt2054/sub-vid#sample-benchmark) in headless Chrome on macOS ARM64 with speaker detection off.

| Runtime & model | Median time | Word errors |
|---|---:|---:|
| macOS native (`SpeechAnalyzer`, on-device) | 0.21 s | 0 / 48* |
| Web (`sub-vid`, Whisper Tiny, WebGPU/WASM) | 1.71 s | 0 / 48 |
| Web (`sub-vid`, Whisper Base, WebGPU/WASM) | 3.89 s | 0 / 48 |

\* `SpeechAnalyzer` transcribes all 48 words and normalizes `"second"` to `"2nd"` (`1 / 48` under strict literal string comparison).

This short synthetic clip measures the demo workflow. Accuracy on conversational speech, background noise, and different accents needs separate testing.

## Frameworks and structure

Zero third-party dependencies and no `WKWebView`. Everything is built on Apple system frameworks and organized into Swift Package targets:

- `SubVidCore`: SRT, WebVTT, plain text, and YouTube/WebVTT chapter parsers, validators, and serializers compatible with `sub-vid/src/subtitles.ts`.
- `SubVidEngine`: `Speech` (`SpeechAnalyzer`, `SpeechTranscriber`, `AssetInventory`), `AVFoundation` (`AVAssetReader` waveform extraction), and `FoundationModels` (`@Generable`, `LanguageModelSession`) chapter generation.
- `SubVidApp`: Native macOS `SwiftUI`, `AVKit` (`AVPlayerView`), and `SwiftData` studio application with `demo.mp3` bundled as a package resource.
- `SubVidBench`: Command-line benchmark runner for `demo.mp3` or any local audio/video file.
- `SubVidCoreTests`: Swift Testing (`@Test`, `#expect`) suite covering subtitle codecs, chapter alignment, waveform downsampling, and chapter generation.
