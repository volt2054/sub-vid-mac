# Sub Vid for macOS

Sub Vid for macOS turns audio and video into editable subtitles and chapter markers natively on Apple Silicon. It is the SwiftUI companion to [Sub Vid](https://github.com/volt2054/sub-vid) ([open the web app](https://sub-vid.pages.dev/)). Recordings, transcripts, and chapters stay on your Mac.

## What you can do

- Transcribe English or Mandarin on-device with Apple's `SpeechAnalyzer`. Choose **Try English Sample** (`Cmd+Shift+O`) to run the included 16-second clip with two synthetic voices.
- Watch synced subtitles over `AVKit` `AVPlayerView` while scrubbing a SwiftUI `Canvas` waveform. Click the waveform to seek, zoom in and scroll through the timeline, or drag a subtitle block to move it. Drag either edge to adjust the start or end time.
- Drop audio, video, SRT, or WebVTT files onto the window, or use the file picker (`Cmd+O` / `Cmd+I`). Edit cue times, speaker labels, and text inline with live validation. Drafts persist locally with SwiftData.
- Generate editable chapter titles anchored to validated cue timestamps using Apple's on-device `FoundationModels` (`Cmd+Shift+G`), with a pause-and-interval fallback if the model is unavailable or returns no usable chapters.
- Translate subtitles between English and Mandarin on-device with Apple's `Translation` framework (`Cmd+Shift+L`), preserving cue timings and speaker labels, previewing translated captions on the video, and exporting a separate translated SRT, WebVTT, or plain text file.
- Edit translations beside the original cues, save both lines in drafts, and export a bilingual SRT from the inspector.
- Open **Shift** and choose **Check drift** to compare cue gaps with the waveform. Review the proposed shifts before applying them to the whole track. Continuous sound or too few gaps can prevent a reliable match.
- Undo and redo edits, check for timing and reading speed issues, and shift checked cues by a number of milliseconds. Leave all boxes unchecked to shift every cue.
- Export subtitles as SRT (`Cmd+E`), WebVTT, or plain text (byte-compatible with `sub-vid`), export or copy chapters for YouTube descriptions or WebVTT chapter tracks, or burn subtitles directly into an MP4 or MOV video (`Cmd+Shift+E`).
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
  G --> K[Apple Translation on-device]
  K --> L[Translated SRT/VTT]
  G --> M[AVVideoComposition + CATextLayer]
  M --> N[Burned-in MP4 or MOV]
```

`SpeechTranscriptionEngine` is a Swift `actor` that decodes the media's audio track into Linear PCM buffers matching `SpeechAnalyzer.bestAvailableAudioFormat`, streams them into `SpeechTranscriber` off the main thread, and yields stage updates, volatile previews, finalized cues, and `ContinuousClock` elapsed-time telemetry over an `AsyncThrowingStream`. Cancelling during transcription cancels the task and calls `analyzer.cancelAndFinishNow()`.

`WaveformExtractor` decodes mono float samples into normalized peak buckets rendered in a SwiftUI `Canvas` alongside clickable cue regions and draggable edge handles.

### Chapter generation

`SpeechAnalyzer` transcribes the audio. You can also import an SRT or WebVTT file and skip transcription. Press `Cmd+Shift+G` to generate chapters from the current subtitles.

`ChapterGenerator` asks Foundation Models for a title and a subtitle cue index per chapter. It discards empty titles and out-of-range indices, uses the corresponding cue start times and removes duplicate timestamps. If the draft, cues or chapters change during generation, the editor discards the pending result.

If the model is unavailable, throws an error or returns no usable suggestions, the inspector explains why the app used the fallback. It starts at the first valid cue, prioritises pauses of at least 1.2 seconds and fills remaining slots at regular cue intervals. To limit extra splits, the fallback uses up to two chapters for transcripts under 30 seconds, three for those under a minute and six by default for longer transcripts. You can edit the titles before exporting.

### Translation and burned-in video export

`SubtitleTranslator` checks `LanguageAvailability` and uses `TranslationSession(installedSource:target:)` to translate valid cues in a batch while preserving cue IDs, timestamps, and speaker labels. If the English and Chinese language packs are not installed yet, the inspector directs you to System Settings to download them.

`SubtitleVideoExporter` builds an `AVVideoComposition` with `AVVideoCompositionCoreAnimationTool` and discrete `CAKeyframeAnimation` opacity keyframes over CoreText-measured `CATextLayer` overlays, then renders to H.264 MP4 or QuickTime MOV via `AVAssetExportSession` with live progress and task cancellation.

## Sample benchmark

This benchmark measures transcription only. It does not evaluate chapter boundaries or titles.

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
- `SubVidEngine`: `Speech` (`SpeechAnalyzer`, `SpeechTranscriber`, `AssetInventory`), `AVFoundation` (`AVAssetReader` waveform extraction and `AVVideoComposition` / `AVAssetExportSession` burned-in video export), `Translation` (`TranslationSession`, `LanguageAvailability`), and `FoundationModels` (`@Generable`, `LanguageModelSession`) chapter generation.
- `SubVidApp`: Native macOS `SwiftUI`, `AVKit` (`AVPlayerView`), and `SwiftData` studio application with `demo.mp3` bundled as a package resource.
- `SubVidBench`: Command-line benchmark runner for `demo.mp3` or any local audio/video file.
- `SubVidCoreTests`: Swift Testing (`@Test`, `#expect`) suite covering subtitle codecs, chapter alignment, waveform downsampling, chapter generation, translation, and burned-in MP4 export.
