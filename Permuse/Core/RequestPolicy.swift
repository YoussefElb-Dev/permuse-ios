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

enum TokenEstimator {
    struct Profile {
        let label: String
        let charsPerWordToken: Double
        let symbolsPerToken: Double
        let cjkPerToken: Double
        let messageOverhead: Int
    }

    static func profile(for model: String) -> Profile {
        let id = model.lowercased()
        if id.contains("claude") {
            return Profile(label: "Claude", charsPerWordToken: 3.7, symbolsPerToken: 1.8, cjkPerToken: 1.15, messageOverhead: 5)
        }
        if id.contains("gemini") {
            return Profile(label: "Gemini", charsPerWordToken: 4.1, symbolsPerToken: 2.1, cjkPerToken: 1.35, messageOverhead: 4)
        }
        if id.contains("gpt") || id.contains("codex") || id.hasPrefix("o1") || id.hasPrefix("o3") || id.hasPrefix("o4") || id.contains("/o1") || id.contains("/o3") || id.contains("/o4") {
            return Profile(label: "GPT / o-series", charsPerWordToken: 4.0, symbolsPerToken: 2.0, cjkPerToken: 1.2, messageOverhead: 4)
        }
        if id.contains("llama") || id.contains("mistral") || id.contains("qwen") || id.contains("deepseek") {
            return Profile(label: "Open-weight", charsPerWordToken: 3.85, symbolsPerToken: 1.9, cjkPerToken: 1.25, messageOverhead: 4)
        }
        return Profile(label: "General", charsPerWordToken: 3.9, symbolsPerToken: 1.95, cjkPerToken: 1.2, messageOverhead: 4)
    }

    static func count(_ text: String, model: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let spec = profile(for: model)
        var asciiWordChars = 0
        var symbols = 0
        var digits = 0
        var multibyte = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if v < 0x80 {
                if (v >= 65 && v <= 90) || (v >= 97 && v <= 122) { asciiWordChars += 1 }
                else if v >= 48 && v <= 57 { digits += 1 }
                else if v == 32 || v == 9 || v == 10 || v == 13 { continue }
                else { symbols += 1 }
            } else {
                multibyte += 1
            }
        }
        let total = Double(asciiWordChars) / spec.charsPerWordToken
            + Double(digits) / 2.6
            + Double(symbols) / spec.symbolsPerToken
            + Double(multibyte) / spec.cjkPerToken
        return max(1, Int(ceil(total)))
    }

    static func estimate(instructions: String, history: [Entry], draft: String, model: String) -> Int {
        let spec = profile(for: model)
        var total = 0
        if !instructions.isEmpty { total += count(instructions, model: model) + spec.messageOverhead }
        for entry in history { total += count(entry.text, model: model) + spec.messageOverhead }
        total += count(draft, model: model) + spec.messageOverhead
        return total
    }
}

struct ContextPlan {
    private let history: [Entry]
    private let instructions: String
    private let draft: String
    private let window: Int?
    private let reserve: Int
    private let model: String?
    private let keep: Int
    let estimated: Int
    let remaining: Int?
    let fractionUsed: Double?
    let modelFamily: String?
    init(history: [Entry], instructions: String, draft: String, window: Int?, reserve: Int, keeping exchanges: Int = 3, model: String? = nil) {
        let trimmedDraft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        self.history = history
        self.instructions = instructions
        self.draft = trimmedDraft
        self.window = window
        self.reserve = max(0, reserve)
        self.model = model
        keep = max(1, exchanges)
        let estimate: Int
        if let model, !model.isEmpty {
            modelFamily = TokenEstimator.profile(for: model).label
            estimate = TokenEstimator.estimate(instructions: instructions, history: history, draft: trimmedDraft, model: model)
        } else {
            modelFamily = nil
            let size = ChatInputSize(instructions: instructions, history: history, question: trimmedDraft)
            estimate = (size.bytes + 3) / 4 + 4 * (history.count + 1 + (instructions.isEmpty ? 0 : 1))
        }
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
    /// Earliest complete messages that must be dropped to fit inside window - reserve.
    var omittedWhenOverBudget: [Entry] {
        guard let window, window > 0, (remaining ?? 0) < 0 else { return [] }
        let target = max(0, window - reserve)
        var dropped = 0
        while dropped < history.count {
            let slice = Array(history[dropped...])
            let plan = ContextPlan(history: slice, instructions: instructions, draft: draft, window: window, reserve: reserve, keeping: keep, model: model)
            if plan.estimated <= target { break }
            dropped += 1
        }
        return Array(history.prefix(dropped))
    }
    var digest: String { ChatContextSummary.excerpts(from: older) }
}
