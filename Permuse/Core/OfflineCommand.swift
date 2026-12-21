import Foundation

/// Exact, local-only commands. Malformed arguments still route here, not to chat.
struct OfflineCommand: Equatable, Sendable {
    enum Tool: String, CaseIterable, Sendable {
        case calc, convert, count, checklist, dedupe, local
        var example: String {
            switch self {
            case .calc: return "/calc 12 * 4"
            case .convert: return "/convert 32 F to C"
            case .count: return "/count your text"
            case .checklist: return "/checklist one item per line"
            case .dedupe: return "/dedupe one item per line"
            case .local: return "/local your question"
            }
        }
    }
    let tool: Tool
    let input: String

    static func parse(_ draft: String) -> Self? {
        let text = draft.drop(while: { $0.isWhitespace })
        guard text.first == "/" else { return nil }
        let token = text.dropFirst().prefix(while: { !$0.isWhitespace })
        guard token.count <= 12, let tool = Tool(rawValue: token.lowercased()) else { return nil }
        return Self(tool: tool, input: String(text[token.endIndex...]).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func run() throws -> String {
        guard input.utf8.count <= 100_000 else { throw WorkflowFailure.tooLarge }
        guard !input.isEmpty else { throw AssistantPluginError("Try " + tool.example) }
        let args = input.split(maxSplits: 4, whereSeparator: { $0.isWhitespace }).map(String.init)
        func display(_ number: Double) -> String {
            String(format: "%.12g", locale: Locale(identifier: "en_US_POSIX"), number)
        }
        switch tool {
        case .calc:
            let ops: [String: AssistantPluginMath] = ["+": .add, "-": .subtract, "*": .multiply, "/": .divide]
            guard args.count == 3, let op = ops[args[1]] ?? AssistantPluginMath(rawValue: args[1]) else {
                throw AssistantPluginError("Use two numbers with +, -, * or /. Try " + tool.example)
            }
            return display(try op.apply(AssistantPluginLocal.number(args[0]), AssistantPluginLocal.number(args[2])))
        case .convert:
            func unit(_ raw: String) -> AssistantPluginUnit? {
                let symbol = raw.lowercased()
                if symbol == "c" { return .celsius }
                if symbol == "f" { return .fahrenheit }
                return AssistantPluginUnit.allCases.first { $0.rawValue.lowercased() == symbol }
            }
            guard args.count == 4, args[2].lowercased() == "to", let from = unit(args[1]), let to = unit(args[3]) else {
                throw AssistantPluginError("Use km, mi, m, ft, kg, lb, C or F. Try " + tool.example)
            }
            return display(try from.convert(AssistantPluginLocal.number(args[0]), to: to)) + " " + to.rawValue
        case .count:
            let words = input.split(whereSeparator: { $0.isWhitespace }).count
            return "\(words) words · \(input.count) characters · \(input.utf8.count) bytes"
        case .checklist, .dedupe:
            let lines = input.split(whereSeparator: { $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            var seen = Set<String>()
            let items = tool == .dedupe ? lines.filter { seen.insert($0).inserted } : lines.map { "- [ ] " + $0 }
            let result = items.joined(separator: "\n")
            guard result.utf8.count <= 100_000 else { throw WorkflowFailure.tooLarge }
            return result
        case .local:
            // An explicit model invocation, never a fallback for arithmetic or other tools.
            guard input.utf8.count <= 8_000 else { throw WorkflowFailure.modelLimit }
            return input
        }
    }
}
