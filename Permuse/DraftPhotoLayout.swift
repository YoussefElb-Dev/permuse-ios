import Foundation

/// The visible caption block is ordinary draft text, so preview, retry, and
/// temporary conversations use the same ordering without a second store.
struct DraftPhotoLayout {
    struct Item: Identifiable {
        let id = UUID()
        let data: Data
        var caption = ""
    }
    var items: [Item]
    var photos: [Data] { items.map(\.data) }
    private var body: String
    private static let header = "Photo captions:\n"

    init(_ photos: [Data], text: String) {
        items = photos.map { Item(data: $0) }; body = text
        guard let marker = text.range(of: Self.header, options: .backwards) else { return }
        let prefix = String(text[..<marker.lowerBound])
        guard prefix.isEmpty || prefix.hasSuffix("\n\n") else { return }
        var parsed = items
        let remainder = text[marker.upperBound...]
        let end = remainder.range(of: "\n\n")?.lowerBound ?? text.endIndex
        let trailingText = String(text[end...])
        for line in text[marker.upperBound..<end].split(separator: "\n", omittingEmptySubsequences: false) {
            guard let index = parsed.indices.first(where: { line.hasPrefix("Photo \($0 + 1): ") }),
                  parsed[index].caption.isEmpty else { return }
            parsed[index].caption = String(line.dropFirst("Photo \(index + 1): ".count))
            guard !parsed[index].caption.isEmpty else { return }
        }
        body = prefix.isEmpty ? String(trailingText.dropFirst(2)) : String(prefix.dropLast(2)) + trailingText
        items = parsed
    }

    mutating func move(_ index: Int, by step: Int) {
        guard items.indices.contains(index), items.indices.contains(index + step) else { return }
        items.swapAt(index, index + step)
    }

    mutating func remove(_ index: Int) {
        if items.indices.contains(index) { items.remove(at: index) }
    }

    func rendered() throws -> String {
        let lines = items.enumerated().compactMap { index, item -> String? in
            let value = item.caption.components(separatedBy: .newlines).joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : "Photo \(index + 1): \(value)"
        }
        guard !lines.isEmpty else { return body }
        let text = body + (body.isEmpty ? "" : "\n\n") + Self.header + lines.joined(separator: "\n")
        guard text.utf8.count <= 100_000 else { throw LocalFailure("Shorten the draft or photo captions first.") }
        return text
    }

    @MainActor static func replaceFirst(with data: Data, in studio: Studio) throws {
        var layout = Self(studio.draftPhotos, text: studio.draft)
        layout.remove(0)
        layout.items.insert(Item(data: data), at: 0)
        studio.draft = try layout.rendered()
        studio.draftPhotos = layout.photos
    }
}
