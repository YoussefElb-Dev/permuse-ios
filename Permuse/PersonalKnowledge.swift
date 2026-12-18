import Foundation
import NaturalLanguage

/// Query-scoped, in-memory search. Never persist text, embeddings or chat selections.
enum PersonalKnowledge {
    struct Passage: Sendable, Equatable {
        let source: String
        let text: String
    }

    struct Results: Sendable {
        let hits: [Passage]
        let semantic: Bool
    }

    @MainActor static func passages(_ studio: Studio, selected: Set<UUID>) -> [Passage] {
        guard !studio.ephemeral, !studio.locked else { return [] }
        let threads = studio.visibleThreads
        var items: [Passage] = []
        for file in studio.bench.files {
            for (page, text) in file.pages.enumerated() where !text.isEmpty {
                items.append(Passage(source: "\(file.name) · p. \(page + 1)", text: text))
            }
        }
        for note in studio.library.privateNotes ?? [] where studio.canAccess(note.projectID) {
            // A moved, deleted or relocked chat must not expose an orphaned note.
            if let id = note.threadID {
                guard threads.contains(where: { $0.id == id && $0.project == note.projectID }) else { continue }
            }
            items.append(Passage(source: "Note · " + note.title, text: note.text))
        }
        for chat in threads where selected.contains(chat.id) {
            for (index, entry) in chat.messages.enumerated() where entry.role != .system && entry.state == .complete && !entry.text.isEmpty {
                items.append(Passage(source: "\(chat.title) · message \(index + 1)", text: entry.text))
            }
        }
        return items
    }

    static func search(_ query: String, in passages: [Passage]) async throws -> Results {
        try Task.checkCancellation()
        let language = NLLanguageRecognizer.dominantLanguage(for: query) ?? .english
        let model = NLEmbedding.sentenceEmbedding(for: language)
        var semantic = false
        let hits = try rank(query, passages) { text in
            let vector = model?.vector(for: text)
            if vector != nil { semantic = true }
            return vector
        }
        return Results(hits: hits, semantic: semantic)
    }

    /// Exact text always wins. Keyword matching remains available if iOS has no
    /// sentence vectors for this language. Keep only the best excerpts in memory.
    static func rank(_ query: String, _ passages: [Passage], vector: (String) -> [Double]?) throws -> [Passage] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        let terms = Set(needle.split(whereSeparator: \.isWhitespace).map(String.init))
        let target = vector(needle)
        var best: [(score: Double, passage: Passage)] = []
        for passage in passages {
            var start = passage.text.startIndex
            while start < passage.text.endIndex {
                try Task.checkCancellation()
                let end = passage.text.index(start, offsetBy: 360, limitedBy: passage.text.endIndex) ?? passage.text.endIndex
                let chunk = String(passage.text[start..<end])
                let exact = chunk.localizedStandardContains(needle)
                let matches = terms.filter { chunk.localizedStandardContains($0) }.count
                var score = exact ? 2.0 : Double(matches) / Double(terms.count)
                if !exact, let target, let candidate = vector(chunk.lowercased()) {
                    let similarity = cosine(target, candidate)
                    if similarity >= 0.45 { score += similarity }
                }
                if score > 0 {
                    let hit = Passage(source: passage.source, text: chunk)
                    let index = best.firstIndex { $0.score < score } ?? best.count
                    if index < 40 {
                        best.insert((score, hit), at: index)
                        if best.count > 40 { best.removeLast() }
                    }
                }
                if end == passage.text.endIndex { break }
                start = passage.text.index(end, offsetBy: -64)
            }
        }
        return best.map(\.passage)
    }

    private static func cosine(_ lhs: [Double], _ rhs: [Double]) -> Double {
        guard lhs.count == rhs.count else { return 0 }
        var dot = 0.0, x = 0.0, y = 0.0
        for (a, b) in zip(lhs, rhs) {
            dot += a * b; x += a * a; y += b * b
        }
        return x > 0 && y > 0 ? dot / sqrt(x * y) : 0
    }
}
