import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct ProviderExportDocument: FileDocument {
    static let readableContentTypes = [UTType.json]

    private let data: Data

    init(providers: [Provider]) throws {
        let payload = try ProviderSettingsExport(providers: providers)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        data = try encoder.encode(payload)
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
