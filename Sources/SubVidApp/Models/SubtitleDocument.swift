import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct TextExportDocument: FileDocument, Equatable {
    static let srtType: UTType = UTType(filenameExtension: "srt") ?? .plainText
    static let vttType: UTType = UTType(filenameExtension: "vtt") ?? .plainText

    var text: String
    var contentType: UTType

    init(text: String, contentType: UTType = .plainText) {
        self.text = text
        self.contentType = contentType
    }

    static var readableContentTypes: [UTType] {
        [.plainText, srtType, vttType]
    }

    static var writableContentTypes: [UTType] {
        [.plainText, srtType, vttType]
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        text = String(decoding: data, as: UTF8.self)
        contentType = configuration.contentType
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
