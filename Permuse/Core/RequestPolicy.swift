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
    private let history: [Entry]
    private let keep: Int
    let estimated: Int
    let remaining: Int?
    let fractionUsed: Double?
    init(history: [Entry], instructions: String, draft: String, window: Int?, reserve: Int, keeping exchanges: Int = 3) {
        self.history = history
        keep = max(1, exchanges)
        let size = ChatInputSize(instructions: instructions, history: history,
                                 question: draft.trimmingCharacters(in: .whitespacesAndNewlines))
        let estimate = (size.bytes + 3) / 4 + 4 * (history.count + 1 + (instructions.isEmpty ? 0 : 1))
        estimated = estimate
        if let window, window > 0 {
            let left = window - estimate - max(0, reserve)
            remaining = left
            fractionUsed = 1 - Double(max(0, left)) / Double(window)
        } else {
            remaining = nil
            fractionUsed = nil
        }
    }
    // The composer updates on every keystroke. Only the summary editor needs the prefix.
    var older: [Entry] {
        let questions = history.indices.filter { history[$0].role == .user }
        return questions.count > keep ? Array(history[..<questions[questions.count - keep]]) : []
    }
    var digest: String { ChatContextSummary.excerpts(from: older) }
}
