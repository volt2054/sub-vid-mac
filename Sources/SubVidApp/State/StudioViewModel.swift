import AppKit
import AVFoundation
import CoreMedia
import Foundation
import Observation
import SubVidCore
import SubVidEngine
import SwiftData
import UniformTypeIdentifiers

// Removes AVFoundation observers off the main actor during deinit.
private final class PlaybackObservation: @unchecked Sendable {
    var onTime: (@Sendable (Int, Bool) -> Void)?
    var onEnded: (@Sendable () -> Void)?

    private var timeToken: Any?
    private var endToken: NSObjectProtocol?
    private weak var player: AVPlayer?

    func start(player: AVPlayer) {
        stop()
        self.player = player

        let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
        timeToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak player] time in
            guard let self, let onTime = self.onTime else { return }
            let seconds = CMTimeGetSeconds(time)
            guard seconds.isFinite else { return }
            let playing = player?.timeControlStatus == .playing
            onTime(max(0, Int((seconds * 1000.0).rounded())), playing)
        }

        if let item = player.currentItem {
            endToken = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification,
                object: item,
                queue: .main
            ) { [weak self] _ in
                self?.onEnded?()
            }
        }
    }

    func stop() {
        if let player, let timeToken {
            player.removeTimeObserver(timeToken)
        }
        if let endToken {
            NotificationCenter.default.removeObserver(endToken)
        }
        timeToken = nil
        endToken = nil
        player = nil
        onTime = nil
        onEnded = nil
    }
}

private final class TranscriptionTaskBox: @unchecked Sendable {
    var task: Task<Void, Never>?

    func cancel() {
        task?.cancel()
        task = nil
    }
}

@MainActor
@Observable
final class StudioViewModel {
    private let engine: SpeechTranscriptionEngine
    private let chapterGenerator: ChapterGenerator
    private let translator: SubtitleTranslator
    private let videoExporter: SubtitleVideoExporter
    private let playbackObservation = PlaybackObservation()
    private let taskBox = TranscriptionTaskBox()
    private let waveformTaskBox = TranscriptionTaskBox()
    private let videoExportTaskBox = TranscriptionTaskBox()

    init(
        engine: SpeechTranscriptionEngine = SpeechTranscriptionEngine(),
        chapterGenerator: ChapterGenerator = ChapterGenerator(),
        translator: SubtitleTranslator = SubtitleTranslator(),
        videoExporter: SubtitleVideoExporter = SubtitleVideoExporter()
    ) {
        self.engine = engine
        self.chapterGenerator = chapterGenerator
        self.translator = translator
        self.videoExporter = videoExporter
    }

    deinit {
        playbackObservation.stop()
        taskBox.cancel()
        waveformTaskBox.cancel()
        videoExportTaskBox.cancel()
    }

    var mediaURL: URL?
    var draftName: String = "Untitled Draft"
    var activeDraftID: UUID?
    var player: AVPlayer?
    var currentTimeMs: Int = 0
    var durationMs: Int = 0
    var isPlaying: Bool = false
    var hasVideoTrack: Bool = false
    var waveformPeaks: [Float] = []

    var language: SpeechLanguage = .en
    var cues: [Cue] = []
    private(set) var undoStack: [[Cue]] = []
    private(set) var redoStack: [[Cue]] = []
    private var editingField: String?
    var selectedCueID: UUID?
    var chapters: [Chapter] = []
    var chapterSourceNote: String?
    var isGeneratingChapters: Bool = false

    var hasTranslation: Bool {
        cues.contains { $0.translation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
    }

    var translatedCues: [Cue] {
        guard hasTranslation else { return [] }
        return cues.map { cue in
            var translated = cue
            if let text = cue.translation?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                translated.text = text
            }
            return translated
        }
    }
    var translatedLanguage: SpeechLanguage?
    var translationElapsedSeconds: Double?
    var translationStatusNote: String?
    var isTranslating: Bool = false
    var showTranslatedOverlay: Bool = false

    var isTranscribing: Bool = false
    var stage: TranscriptionStage?
    var progress: Double?
    var volatileText: String?
    var telemetry: TranscriptionTelemetry?
    var errorMessage: String?

    var isExportingVideo: Bool = false
    var videoExportProgress: Double?
    var videoExportNote: String?
    var lastExportedVideoURL: URL?

    var showInspector: Bool = true
    var isMediaImporterPresented: Bool = false
    var isSubtitleImporterPresented: Bool = false
    var isExporterPresented: Bool = false
    var exportDocument: TextExportDocument = TextExportDocument(text: "")
    var exportFilename: String = "subtitles"
    var exportContentType: UTType = .plainText

    var activeCue: Cue? {
        SubtitleCodec.activeCue(in: cues, atMs: currentTimeMs)
    }

    var activeDisplayCue: Cue? {
        guard var cue = activeCue else { return nil }
        if showTranslatedOverlay, let text = cue.translation?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            cue.text = text
        }
        return cue
    }

    var allCuesValid: Bool {
        !cues.isEmpty && cues.allSatisfy(SubtitleCodec.isValidCue)
    }

    var canExportVideo: Bool {
        hasVideoTrack && allCuesValid && !isExportingVideo
    }

    var selectedCue: Cue? {
        guard let selectedCueID else { return nil }
        return cues.first { $0.id == selectedCueID }
    }

    func loadMedia(url: URL, modelContext: ModelContext?, resetDraft: Bool = true) {
        cancelTranscription()
        cancelVideoExport()
        waveformTaskBox.cancel()
        detachPlayer()

        mediaURL = url
        currentTimeMs = 0
        durationMs = 0
        hasVideoTrack = false
        waveformPeaks = []
        isPlaying = false
        videoExportNote = nil
        lastExportedVideoURL = nil
        errorMessage = nil

        if resetDraft {
            activeDraftID = nil
            draftName = url.deletingPathExtension().lastPathComponent
            cues = []
            chapters = []
            selectedCueID = nil
            chapterSourceNote = nil
            clearTranslation()
            telemetry = nil
            stage = nil
            progress = nil
        }

        let newPlayer = AVPlayer(url: url)
        player = newPlayer
        attachObservation(to: newPlayer)

        waveformTaskBox.task = Task { [weak self] in
            guard let self else { return }
            let asset = AVURLAsset(url: url)
            if let tracks = try? await asset.loadTracks(withMediaType: .video), !Task.isCancelled {
                self.hasVideoTrack = !tracks.isEmpty
            }
            if let duration = try? await asset.load(.duration) {
                let seconds = CMTimeGetSeconds(duration)
                if seconds.isFinite && !Task.isCancelled {
                    self.durationMs = max(0, Int((seconds * 1000.0).rounded()))
                }
            }
            do {
                let waveform = try await WaveformExtractor.extract(from: url, bucketCount: 48_000)
                guard !Task.isCancelled else { return }
                self.waveformPeaks = waveform.peaks
                if self.durationMs == 0 {
                    self.durationMs = waveform.durationMs
                }
            } catch {
                // Waveform decoding is best-effort; playback still works without peaks.
            }
        }

        if let modelContext, resetDraft {
            saveCurrentDraft(in: modelContext)
        }
    }

    func loadSampleClip(modelContext: ModelContext?) {
        guard let url = Bundle.module.url(forResource: "demo", withExtension: "mp3") else {
            errorMessage = "The bundled demo clip is unavailable."
            return
        }
        loadMedia(url: url, modelContext: modelContext)
        startTranscription(modelContext: modelContext)
    }

    func startTranscription(modelContext: ModelContext?) {
        guard let url = mediaURL else {
            errorMessage = "Open a media file before transcribing."
            return
        }

        cancelTranscription()
        isTranscribing = true
        stage = .preparingModel
        progress = nil
        volatileText = nil
        telemetry = nil
        errorMessage = nil
        cues = []
        chapterSourceNote = nil
        clearTranslation()
        selectedCueID = nil

        let language = self.language
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                for try await event in self.engine.transcribe(url: url, language: language) {
                    if Task.isCancelled { break }
                    switch event {
                    case .stage(let stage, let progress):
                        self.stage = stage
                        self.progress = progress
                    case .partial(let partialCues, let text):
                        self.cues = partialCues
                        self.volatileText = text
                    case .completed(let completedCues, let info):
                        self.cues = completedCues
                        self.volatileText = nil
                        self.telemetry = info
                        self.stage = .completed
                        self.progress = 1
                        if let modelContext {
                            self.saveCurrentDraft(in: modelContext)
                        }
                    }
                }
            } catch is CancellationError {
                // User-initiated cancellation: no error to report.
            } catch {
                self.errorMessage = error.localizedDescription
            }
            self.isTranscribing = false
        }
        taskBox.task = task
    }

    func cancelTranscription() {
        taskBox.cancel()
        isTranscribing = false
        volatileText = nil
        if stage != .completed {
            stage = nil
            progress = nil
        }
    }

    func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    func seek(toMs milliseconds: Int) {
        let clamped = max(0, durationMs > 0 ? min(milliseconds, durationMs) : max(0, milliseconds))
        currentTimeMs = clamped
        player?.seek(
            to: CMTime(value: Int64(clamped), timescale: 1000),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    func jumpToPreviousCue() {
        let starts = cues.filter(SubtitleCodec.isValidCue).map(\.startMs).sorted()
        guard let target = starts.last(where: { $0 < currentTimeMs - 100 }) ?? starts.first else { return }
        seek(toMs: target)
        selectCue(atStartMs: target)
    }

    func jumpToNextCue() {
        let starts = cues.filter(SubtitleCodec.isValidCue).map(\.startMs).sorted()
        guard let target = starts.first(where: { $0 > currentTimeMs }) else { return }
        seek(toMs: target)
        selectCue(atStartMs: target)
    }

    private func saveUndo(field: String? = nil) {
        if let field, field == editingField { return }
        editingField = field
        redoStack.removeAll()
        undoStack.append(cues)
        if undoStack.count > 30 { undoStack.removeFirst() }
    }

    func finishEditing() {
        editingField = nil
    }

    func undoEdit(redo: Bool = false) {
        guard let previous = redo ? redoStack.popLast() : undoStack.popLast() else { return }
        finishEditing()
        if redo {
            undoStack.append(cues)
        } else {
            redoStack.append(cues)
        }
        cues = previous
        if selectedCue == nil { selectedCueID = cues.first?.id }
        translationStatusNote = nil
    }

    private func resetHistory() {
        finishEditing()
        undoStack.removeAll()
        redoStack.removeAll()
    }

    func applyDriftCorrection(_ corrected: [Cue]) {
        guard corrected != cues, corrected.map(\.id) == cues.map(\.id) else { return }
        saveUndo()
        cues = corrected
    }

    func shiftCues(_ ids: Set<UUID>, by milliseconds: Int) {
        let selected = cues.filter { ids.isEmpty || ids.contains($0.id) }
        guard allCuesValid, milliseconds != 0 else { return }
        guard let first = selected.map(\.startMs).min(), let last = selected.map(\.endMs).max() else { return }
        guard milliseconds >= -first, milliseconds <= Int.max - last else {
            errorMessage = "The shift would put a cue outside the supported time range."
            return
        }
        saveUndo()
        for index in cues.indices where ids.isEmpty || ids.contains(cues[index].id) {
            cues[index].startMs += milliseconds
            cues[index].endMs += milliseconds
        }
    }

    func addCue() {
        saveUndo()
        let start = currentTimeMs
        let cue = Cue(startMs: start, endMs: start + 2_000, text: "New caption")
        cues.append(cue)
        selectedCueID = cue.id
    }

    func deleteCue(id: UUID) {
        saveUndo()
        cues.removeAll { $0.id == id }
        if selectedCueID == id {
            selectedCueID = cues.first?.id
        }
    }

    func updateTimelineCue(_ cue: Cue) {
        guard let index = cues.firstIndex(where: { $0.id == cue.id }), SubtitleCodec.isValidCue(cue) else { return }
        saveUndo()
        cues[index].startMs = cue.startMs
        cues[index].endMs = cue.endMs
    }

    func updateCueTiming(id: UUID, startMs: Int, endMs: Int) {
        guard let index = cues.firstIndex(where: { $0.id == id }) else { return }
        let upperBound = durationMs > 0 ? durationMs : max(startMs, endMs)
        let start = max(0, min(startMs, upperBound))
        let end = max(start + 100, min(endMs, max(upperBound, start + 100)))
        guard cues[index].startMs != start || cues[index].endMs != end else { return }
        saveUndo()
        cues[index].startMs = start
        cues[index].endMs = end
    }

    func updateCueText(id: UUID, text: String) {
        guard let index = cues.firstIndex(where: { $0.id == id }) else { return }
        guard cues[index].text != text else { return }
        saveUndo(field: "text-\(id)")
        cues[index].text = text
    }

    func updateTranslation(id: UUID, text: String) {
        guard let index = cues.firstIndex(where: { $0.id == id }) else { return }
        guard (cues[index].translation ?? "") != text else { return }
        saveUndo(field: "translation-\(id)")
        cues[index].translation = text
    }

    func updateCueSpeaker(id: UUID, speaker: String?) {
        guard let index = cues.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = speaker?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed?.isEmpty ?? true) ? nil : trimmed
        guard cues[index].speaker != normalized else { return }
        saveUndo(field: "speaker-\(id)")
        cues[index].speaker = normalized
    }

    func generateChapters(modelContext: ModelContext?) async {
        guard cues.contains(where: SubtitleCodec.isValidCue) else {
            chapterSourceNote = "Add valid subtitles before generating chapters."
            return
        }
        isGeneratingChapters = true
        defer { isGeneratingChapters = false }

        let draftID = activeDraftID
        let transcript = cues
        let previousChapters = chapters
        let result = await chapterGenerator.generateChapters(from: transcript)
        guard activeDraftID == draftID, cues == transcript, chapters == previousChapters else { return }

        chapters = result.chapters
        switch result.source {
        case .foundationModels:
            chapterSourceNote = "Generated with Apple Foundation Models on this Mac."
        case .fallback(let reason):
            chapterSourceNote = "Using pauses and intervals. \(reason)"
        }
        if let modelContext {
            saveCurrentDraft(in: modelContext)
        }
    }

    func addChapter() {
        let chapter = Chapter(startMs: currentTimeMs, title: "New chapter")
        chapters.append(chapter)
    }

    func deleteChapter(id: UUID) {
        chapters.removeAll { $0.id == id }
    }

    func updateChapterTitle(id: UUID, title: String) {
        guard let index = chapters.firstIndex(where: { $0.id == id }) else { return }
        chapters[index].title = title
    }

    func translateSubtitles() async {
        guard allCuesValid else {
            translationStatusNote = "Add valid subtitles before translating."
            return
        }

        isTranslating = true
        translationStatusNote = nil
        defer { isTranslating = false }

        let draftID = activeDraftID
        let transcript = cues
        let source = language
        let target = language.translationTarget

        do {
            let result = try await translator.translate(cues: transcript, from: source, to: target)
            guard activeDraftID == draftID, cues == transcript, language == source else { return }
            saveUndo()
            for (index, translated) in result.cues.enumerated() {
                cues[index].translation = translated.text
            }
            translatedLanguage = result.targetLanguage
            translationElapsedSeconds = result.elapsedSeconds
            translationStatusNote = String(
                format: "%@ · %.2f s · %d cues",
                result.targetLanguage.displayName,
                result.elapsedSeconds,
                result.cues.count
            )
        } catch is CancellationError {
            return
        } catch {
            guard activeDraftID == draftID, cues == transcript, language == source else { return }
            translationStatusNote = error.localizedDescription
        }
    }

    private func clearTranslation() {
        resetHistory()
        translatedLanguage = nil
        translationElapsedSeconds = nil
        translationStatusNote = nil
        showTranslatedOverlay = false
    }

    func prepareTranslatedSubtitleExport(format: SubtitleFormat, bilingual: Bool = false) {
        guard hasTranslation, allCuesValid else { return }
        exportDocument = TextExportDocument(
            text: SubtitleCodec.writeSubtitles(bilingual ? cues : translatedCues, format: format, bilingual: bilingual),
            contentType: Self.contentType(for: format)
        )
        let suffix = bilingual ? "bilingual" : (translatedLanguage ?? language.translationTarget).rawValue
        let baseName = draftName.isEmpty ? "subtitles" : draftName
        exportFilename = "\(baseName)-\(suffix)"
        exportContentType = exportDocument.contentType
        isExporterPresented = true
    }

    func exportSubtitledVideo(format: VideoExportFormat = .mp4) {
        guard let sourceURL = mediaURL, hasVideoTrack else {
            errorMessage = VideoExportError.noVideoTrack.localizedDescription
            return
        }
        let cuesToBurn = (showTranslatedOverlay && hasTranslation) ? translatedCues : cues
        guard cuesToBurn.contains(where: SubtitleCodec.isValidCue) else {
            errorMessage = VideoExportError.noValidCues.localizedDescription
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [format == .mp4 ? .mpeg4Movie : .quickTimeMovie]
        panel.canCreateDirectories = true
        let baseName = draftName.isEmpty ? "video" : draftName
        let suffix = (showTranslatedOverlay && hasTranslation)
            ? "-\((translatedLanguage ?? language.translationTarget).rawValue)-subtitled"
            : "-subtitled"
        panel.nameFieldStringValue = "\(baseName)\(suffix).\(format.fileExtension)"

        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }

        cancelVideoExport()
        isExportingVideo = true
        videoExportProgress = 0
        videoExportNote = nil
        lastExportedVideoURL = nil
        errorMessage = nil

        videoExportTaskBox.task = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.videoExporter.export(
                    sourceURL: sourceURL,
                    cues: cuesToBurn,
                    to: destinationURL,
                    format: format
                ) { [weak self] fraction in
                    Task { @MainActor in
                        self?.videoExportProgress = fraction
                    }
                }
                guard !Task.isCancelled else { return }
                self.lastExportedVideoURL = result.outputURL
                self.videoExportNote = String(
                    format: "Exported %d×%d %@ · %.2f s",
                    result.renderWidth,
                    result.renderHeight,
                    format.rawValue.uppercased(),
                    result.elapsedSeconds
                )
            } catch is CancellationError {
                self.videoExportNote = "Video export cancelled."
            } catch {
                self.errorMessage = error.localizedDescription
            }
            self.isExportingVideo = false
            self.videoExportProgress = nil
        }
    }

    func cancelVideoExport() {
        videoExportTaskBox.cancel()
        isExportingVideo = false
        videoExportProgress = nil
    }

    func revealExportedVideo() {
        guard let url = lastExportedVideoURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func importSubtitles(from url: URL, modelContext: ModelContext?) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            let data = try Data(contentsOf: url)
            let contents = String(decoding: data, as: UTF8.self)
            cues = try SubtitleCodec.readSubtitles(contents)
            chapterSourceNote = nil
            clearTranslation()
            selectedCueID = cues.first?.id
            if mediaURL == nil {
                draftName = url.deletingPathExtension().lastPathComponent
            }
            errorMessage = nil
            if let modelContext {
                saveCurrentDraft(in: modelContext)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func prepareSubtitleExport(format: SubtitleFormat) {
        exportDocument = TextExportDocument(
            text: SubtitleCodec.writeSubtitles(cues, format: format),
            contentType: Self.contentType(for: format)
        )
        exportFilename = draftName.isEmpty ? "subtitles" : draftName
        exportContentType = exportDocument.contentType
        isExporterPresented = true
    }

    func prepareChapterExport(format: ChapterExportFormat) {
        let text: String
        switch format {
        case .youtube:
            text = ChapterCodec.formatYouTubeChapters(chapters)
        case .webvtt:
            text = ChapterCodec.formatWebVTTChapters(chapters, totalDurationMs: durationMs > 0 ? durationMs : nil)
        }
        exportDocument = TextExportDocument(
            text: text,
            contentType: format == .youtube ? .plainText : TextExportDocument.vttType
        )
        let baseName = draftName.isEmpty ? "chapters" : "\(draftName)-chapters"
        exportFilename = baseName
        exportContentType = exportDocument.contentType
        isExporterPresented = true
    }

    func copyYouTubeChapters() {
        let text = ChapterCodec.formatYouTubeChapters(chapters)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func saveCurrentDraft(in modelContext: ModelContext) {
        if let activeDraftID,
           let existing = fetchDraft(id: activeDraftID, in: modelContext) {
            existing.name = draftName
            existing.update(cues: cues, chapters: chapters, language: language, mediaURL: mediaURL)
        } else {
            let draft = SavedDraft(
                name: draftName,
                mediaURLString: mediaURL?.absoluteString,
                languageRawValue: language.rawValue,
                cuesJSON: Self.encode(cues),
                chaptersJSON: Self.encode(chapters),
                updatedAt: .now
            )
            modelContext.insert(draft)
            activeDraftID = draft.id
        }
        try? modelContext.save()
    }

    func loadDraft(_ draft: SavedDraft) {
        cancelTranscription()
        activeDraftID = draft.id
        draftName = draft.name
        language = draft.language
        cues = draft.decodedCues()
        chapters = draft.decodedChapters()
        selectedCueID = cues.first?.id
        chapterSourceNote = nil
        clearTranslation()
        telemetry = nil
        errorMessage = nil
        if let url = draft.mediaURL, FileManager.default.fileExists(atPath: url.path) {
            loadMedia(url: url, modelContext: nil, resetDraft: false)
        } else {
            waveformTaskBox.cancel()
            cancelVideoExport()
            detachPlayer()
            mediaURL = nil
            hasVideoTrack = false
            waveformPeaks = []
            durationMs = cues.map(\.endMs).max() ?? 0
            currentTimeMs = 0
            isPlaying = false
        }
    }

    func deleteDraft(_ draft: SavedDraft, in modelContext: ModelContext) {
        modelContext.delete(draft)
        try? modelContext.save()
        if activeDraftID == draft.id {
            activeDraftID = nil
        }
    }

    @discardableResult
    func handleDroppedURLs(_ urls: [URL], modelContext: ModelContext?) -> Bool {
        var handled = false
        for url in urls {
            switch url.pathExtension.lowercased() {
            case "srt", "vtt":
                importSubtitles(from: url, modelContext: modelContext)
                handled = true
            case "mp3", "m4a", "wav", "aac", "flac", "mp4", "mov", "m4v":
                loadMedia(url: url, modelContext: modelContext)
                handled = true
            default:
                continue
            }
        }
        return handled
    }

    private func attachObservation(to player: AVPlayer) {
        playbackObservation.onTime = { [weak self] milliseconds, playing in
            MainActor.assumeIsolated {
                self?.currentTimeMs = milliseconds
                self?.isPlaying = playing
            }
        }
        playbackObservation.onEnded = { [weak self] in
            MainActor.assumeIsolated {
                self?.isPlaying = false
            }
        }
        playbackObservation.start(player: player)
    }

    private func detachPlayer() {
        playbackObservation.stop()
        player?.pause()
        player = nil
    }

    private func selectCue(atStartMs startMs: Int) {
        selectedCueID = cues.first { $0.startMs == startMs }?.id
    }

    private func fetchDraft(id: UUID, in context: ModelContext) -> SavedDraft? {
        let descriptor = FetchDescriptor<SavedDraft>(predicate: #Predicate { $0.id == id })
        return try? context.fetch(descriptor).first
    }

    private static func encode<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }

    private static func contentType(for format: SubtitleFormat) -> UTType {
        switch format {
        case .srt: return srtType
        case .vtt: return vttType
        case .txt: return .plainText
        }
    }

    private static var srtType: UTType { TextExportDocument.srtType }
    private static var vttType: UTType { TextExportDocument.vttType }
}
