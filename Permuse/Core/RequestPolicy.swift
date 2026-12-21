import Foundation

enum RequestPolicy {
    static let localKey = "privacy.localOnly"
    static var localOnly: Bool { UserDefaults.standard.bool(forKey: localKey) }
    struct Offline: LocalizedError {
        var errorDescription: String? { "Local-only mode is on. No request was sent." }
    }
    static func checkNetwork(_ settings: UserDefaults = .standard) throws {
        if settings.bool(forKey: localKey) { throw Offline() }
    }
    static func limitKey(_ provider: UUID) -> String { "privacy.monthly." + provider.uuidString }
}

enum Shield {
    // Bounded patterns keep pasted text and OCR input predictable. Never keep matches in logs.
    static let pattern = #"(?i)\b(?:password|passcode|api[_ -]?key|secret|authorization|token)\s{0,8}[:=]\s{0,8}(?:bearer\s+)?[^\s,;]+|\b(?:sk-|ghp_|github_pat_|AKIA)[\w-]{8,}|[\w.%+-]{1,64}@[\w.-]{1,200}\.[a-z]{2,24}\b|\b\d{3}-\d{2}-\d{4}\b|(?<!\d)\+?\d[\d ().-]{7,28}\d(?!\d)"#
    static func contains(_ text: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    static func redact(_ text: String) -> String {
        text.replacingOccurrences(of: pattern, with: "[redacted]", options: .regularExpression)
    }
}

struct ContextPlan {
    let older: [Entry]
    let estimated: Int
    let remaining: Int?
    init(history: [Entry], instructions: String, draft: String, window: Int?, reserve: Int) {
        let size = ChatInputSize(instructions: instructions, history: history, question: draft)
        let estimate = (size.bytes + 3) / 4 + 4 * (history.count + 1)
        estimated = estimate
        remaining = window.flatMap { $0 > 0 ? $0 - estimate - max(0, reserve) : nil }
        let questions = history.indices.filter { history[$0].role == .user }
        older = questions.count > 3 ? Array(history[..<questions[questions.count - 3]]) : []
    }
    // Extractive, not generative. Sample across the prefix rather than silently dropping its end.
    var digest: String {
        let strideSize = max(1, (older.count + 11) / 12)
        return stride(from: 0, to: older.count, by: strideSize).compactMap { i -> String? in
            let entry = older[i]
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let excerpt = text.prefix(180).prefix { !$0.isNewline }
            return (entry.role == .user ? "Q: " : "A: ") + excerpt + (text.count > excerpt.count ? "…" : "")
        }.joined(separator: "\n")
    }
}
