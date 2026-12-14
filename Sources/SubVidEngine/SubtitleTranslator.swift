import Foundation
import SubVidCore
import Translation

public enum TranslationAvailabilityStatus: Sendable, Equatable {
    case installed
    case downloadRequired(String)
    case unsupported(String)
}

public struct SubtitleTranslationResult: Sendable, Equatable {
    public let cues: [Cue]
    public let sourceLanguage: SpeechLanguage
    public let targetLanguage: SpeechLanguage
    public let elapsedSeconds: Double

    public init(
        cues: [Cue],
        sourceLanguage: SpeechLanguage,
        targetLanguage: SpeechLanguage,
        elapsedSeconds: Double
    ) {
        self.cues = cues
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.elapsedSeconds = elapsedSeconds
    }
}

public enum SubtitleTranslationError: LocalizedError, Sendable, Equatable {
    case noValidCues
    case languagePackNotInstalled(source: String, target: String)
    case unsupportedPairing(source: String, target: String)
    case translationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noValidCues:
            return "Add valid subtitles before translating."
        case .languagePackNotInstalled(let source, let target):
            return "Download the \(source) and \(target) translation languages in System Settings > General > Language & Region > Translation Languages."
        case .unsupportedPairing(let source, let target):
            return "On-device translation between \(source) and \(target) is not supported on this Mac."
        case .translationFailed(let reason):
            return "Translation failed: \(reason)"
        }
    }
}

public actor SubtitleTranslator {
    public init() {}

    public func availability(
        from source: SpeechLanguage,
        to target: SpeechLanguage
    ) async -> TranslationAvailabilityStatus {
        let availability = LanguageAvailability()
        let status = await availability.status(
            from: Locale.Language(identifier: source.translationLocaleIdentifier),
            to: Locale.Language(identifier: target.translationLocaleIdentifier)
        )
        switch status {
        case .installed:
            return .installed
        case .supported:
            return .downloadRequired(
                "Download \(source.displayName) and \(target.displayName) in System Settings > General > Language & Region > Translation Languages."
            )
        case .unsupported:
            return .unsupported(
                "On-device translation between \(source.displayName) and \(target.displayName) is unavailable on this Mac."
            )
        @unknown default:
            return .unsupported("Apple Translation is unavailable on this Mac.")
        }
    }

    public func translate(
        cues: [Cue],
        from source: SpeechLanguage,
        to target: SpeechLanguage
    ) async throws -> SubtitleTranslationResult {
        let status = await availability(from: source, to: target)
        switch status {
        case .installed:
            break
        case .downloadRequired:
            throw SubtitleTranslationError.languagePackNotInstalled(
                source: source.displayName,
                target: target.displayName
            )
        case .unsupported:
            throw SubtitleTranslationError.unsupportedPairing(
                source: source.displayName,
                target: target.displayName
            )
        }

        let sourceLang = Locale.Language(identifier: source.translationLocaleIdentifier)
        let targetLang = Locale.Language(identifier: target.translationLocaleIdentifier)

        return try await translate(cues: cues, from: source, to: target) { batch in
            // Use TranslationSession(installedSource:target:) directly so translation stays decoupled from SwiftUI views.
            let session = TranslationSession(installedSource: sourceLang, target: targetLang)
            let requests = batch.map {
                TranslationSession.Request(sourceText: $0.text, clientIdentifier: $0.id.uuidString)
            }
            do {
                let responses = try await session.translations(from: requests)
                var mapped: [UUID: String] = [:]
                for response in responses {
                    if let rawID = response.clientIdentifier, let id = UUID(uuidString: rawID) {
                        mapped[id] = response.targetText
                    }
                }
                return mapped
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw SubtitleTranslationError.translationFailed(error.localizedDescription)
            }
        }
    }

    public func translate(
        cues: [Cue],
        from source: SpeechLanguage,
        to target: SpeechLanguage,
        perform: @Sendable ([Cue]) async throws -> [UUID: String]
    ) async throws -> SubtitleTranslationResult {
        let validCues = cues.filter(SubtitleCodec.isValidCue)
        guard !validCues.isEmpty else {
            throw SubtitleTranslationError.noValidCues
        }

        let clock = ContinuousClock()
        let startedAt = clock.now
        try Task.checkCancellation()

        let translations = try await perform(validCues)
        try Task.checkCancellation()

        let merged = SubtitleCodec.applyingTranslations(translations, to: validCues)
        let duration = clock.now - startedAt
        let elapsed = max(
            0,
            Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        )

        return SubtitleTranslationResult(
            cues: merged,
            sourceLanguage: source,
            targetLanguage: target,
            elapsedSeconds: elapsed
        )
    }
}
