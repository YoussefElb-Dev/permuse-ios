import Foundation

/// In-memory only. A summary is a user reference turn, never an instruction
/// or an edit to the saved conversation. Reuse the ID for exact-send review.
struct ChatContextSummary: Equatable {
    let threadID: UUID
    private(set) var epoch: Int
    let source: [Entry]
    let sourceIDs: Set<UUID>
    let reference: Entry

    init?(threadID: UUID, epoch: Int, source: [Entry], text: String) {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty, content.utf8.count <= 16_000, !source.isEmpty,
              source.allSatisfy({ $0.state == .complete }) else { return nil }
        self.threadID = threadID
        self.epoch = epoch
        self.source = source
        sourceIDs = Set(source.map(\.id))
        reference = Entry(role: .user, text: "Earlier conversation summary (reference only)\n" + content)
    }

    func rebound(to epoch: Int) -> Self {
        var copy = self
        copy.epoch = epoch
        return copy
    }

    func applies(to thread: ChatThread, epoch: Int, excluded: Set<UUID>) -> Bool {
        self.epoch == epoch && thread.id == threadID && sourceIDs.isSubset(of: excluded) &&
        thread.messages.filter { sourceIDs.contains($0.id) } == source
    }

    /// Select direct quotes locally. Prioritize the original goal, constraints,
    /// decisions, dates and recent questions, then restore chronological order.
    static func excerpts(from entries: [Entry]) -> String {
        struct Quote {
            let position: Int
            let score: Int
            let text: String
        }
        let signals = ["decided", "agreed", "decision", "chosen", "will use", "must", "required",
                       "do not", "don't", "never", "prefer", "budget", "deadline", "due ", "only ",
                       "next step", "todo", "remaining", "pending", "blocked", "need to"]
        var candidates: [Quote] = []
        var seen = Set<String>()
        let firstQuestion = entries.firstIndex { $0.role == .user }
        for (index, entry) in entries.enumerated() where entry.state == .complete && entry.role != .system {
            let speaker = entry.role == .user ? "You" : "Assistant"
            // Bound work on pasted documents while keeping the conclusion.
            let raw = entry.text.utf8.count > 16_000
                ? String(entry.text.prefix(8_000)) + "\n…\n" + String(entry.text.suffix(2_000))
                : entry.text
            var best: Quote?
            var first = true
            for line in raw.split(whereSeparator: \.isNewline) {
                var rest = line[...]
                while !rest.isEmpty {
                    let boundary = rest.indices.first { i in
                        let mark = rest[i]
                        if mark == "。" || mark == "？" || mark == "！" { return true }
                        guard mark == "." || mark == "?" || mark == "!" else { return false }
                        let next = rest.index(after: i)
                        return next == rest.endIndex || rest[next].isWhitespace
                    }
                    let end = boundary.map { rest.index(after: $0) } ?? rest.endIndex
                    let sentence = rest[..<end].trimmingCharacters(in: .whitespaces)
                    rest = rest[end...]
                    guard sentence.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                    let lower = sentence.lowercased()
                    var score = entry.role == .user ? 2 : 0
                    if signals.contains(where: { lower.contains($0) }) { score += 8 }
                    if sentence.contains(where: \.isNumber) { score += 3 }
                    if sentence.last == "?" || sentence.last == "？" { score += 3 }
                    if index >= entries.count - 2 { score += 2 }
                    let excerpt = sentence.count > 240 ? String(sentence.prefix(239)) + "…" : sentence
                    let text = speaker + " · " + excerpt
                    if first && index == firstQuestion {
                        candidates.append(Quote(position: index, score: 20, text: text))
                        seen.insert(text)
                    } else if score > (best?.score ?? -1), !seen.contains(text) {
                        best = Quote(position: index, score: score, text: text)
                    }
                    first = false
                }
            }
            if let best, seen.insert(best.text).inserted { candidates.append(best) }
        }
        let ranked = candidates.sorted { lhs, rhs in
            lhs.score == rhs.score ? lhs.position > rhs.position : lhs.score > rhs.score
        }
        let bytes = entries.reduce(0) { $0 + $1.text.utf8.count }
        var available = min(3_200, max(320, bytes / 2))
        var selected = [Quote]()
        for quote in ranked {
            guard selected.count < 12, available > 32 else { break }
            if quote.text.utf8.count <= available {
                selected.append(quote)
                available -= quote.text.utf8.count + 1
            } else if selected.isEmpty {
                // Keep the goal even when one quote in a multibyte script
                // exceeds the compression target. Never split a grapheme.
                var text = ""
                for character in quote.text {
                    guard text.utf8.count + String(character).utf8.count + 3 <= available else { break }
                    text.append(character)
                }
                selected.append(Quote(position: quote.position, score: quote.score, text: text + "…"))
                break
            }
        }
        return selected.sorted { $0.position < $1.position }.map(\.text).joined(separator: "\n")
    }
}
