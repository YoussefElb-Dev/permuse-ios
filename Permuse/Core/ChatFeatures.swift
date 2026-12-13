import Foundation

struct ModelPreset: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var route: ChatRoute
    var effort: ReasoningEffort?
    var instructions: String
}

struct TokenUsage: Codable, Equatable, Sendable {
    let prompt_tokens: Int?
    let completion_tokens: Int?
    let total_tokens: Int?
    var total: Int? { total_tokens ?? prompt_tokens.flatMap { prompt in completion_tokens.map { prompt + $0 } } }
}

struct ReplyInfo: Decodable, Sendable {
    var model: String?
    var usage: TokenUsage?
}

extension ChatThread {
    func branch(through entryID: UUID, to destination: ChatRoute) -> ChatThread? {
        guard let index = messages.firstIndex(where: { $0.id == entryID }), messages[index].state != .writing else { return nil }
        var copy = ChatThread(reasoningEffort: reasoningEffort, route: destination)
        copy.title = String(("Branch · " + title).prefix(100))
        copy.project = project; copy.forkEntry = entryID; copy.parent = id
        copy.instructions = instructions
        copy.messages = messages[...index].map { original in var e = original; if e.role == .assistant && e.model == nil { e.model = route.model }; return e }
        return copy
    }

    var markdown: String {
        var result = "# " + title + "\n\n"
        for entry in messages {
            result += "## " + (entry.role == .user ? "You" : (entry.model ?? route.model)) + "\n\n"
            if entry.imageID != nil { result += "[Attached image]\n\n" }
            result += entry.text
            if let note = entry.note { result += "\n\n> " + note }
            result += "\n\n"
        }
        return result
    }
}
