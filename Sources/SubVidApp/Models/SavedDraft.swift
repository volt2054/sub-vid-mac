import Foundation
import SwiftData
import SubVidCore

@Model
final class SavedDraft {
    var id: UUID
    var name: String
    var mediaURLString: String?
    var languageRawValue: String
    var cuesJSON: Data
    var chaptersJSON: Data
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        mediaURLString: String? = nil,
        languageRawValue: String = SpeechLanguage.en.rawValue,
        cuesJSON: Data = Data(),
        chaptersJSON: Data = Data(),
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.mediaURLString = mediaURLString
        self.languageRawValue = languageRawValue
        self.cuesJSON = cuesJSON
        self.chaptersJSON = chaptersJSON
        self.updatedAt = updatedAt
    }

    func decodedCues() -> [Cue] {
        Self.decodeArray(from: cuesJSON)
    }

    func decodedChapters() -> [Chapter] {
        Self.decodeArray(from: chaptersJSON)
    }

    var language: SpeechLanguage {
        SpeechLanguage(rawValue: languageRawValue) ?? .en
    }

    var mediaURL: URL? {
        guard let mediaURLString, !mediaURLString.isEmpty else { return nil }
        return URL(string: mediaURLString)
    }

    func update(cues: [Cue], chapters: [Chapter], language: SpeechLanguage, mediaURL: URL?) {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(cues) {
            cuesJSON = data
        }
        if let data = try? encoder.encode(chapters) {
            chaptersJSON = data
        }
        languageRawValue = language.rawValue
        mediaURLString = mediaURL?.absoluteString
        updatedAt = .now
    }

    private static func decodeArray<Element: Decodable>(from data: Data) -> [Element] {
        guard !data.isEmpty else { return [] }
        return (try? JSONDecoder().decode([Element].self, from: data)) ?? []
    }
}
