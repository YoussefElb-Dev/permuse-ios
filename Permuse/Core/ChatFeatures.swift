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
    var total: Int? {
        if let total_tokens { return total_tokens >= 0 ? total_tokens : nil }
        guard let prompt_tokens, let completion_tokens, prompt_tokens >= 0, completion_tokens >= 0 else {return nil}
        let sum = prompt_tokens.addingReportingOverflow(completion_tokens); return sum.overflow ? nil : sum.partialValue
    }
}

struct ReplyInfo: Decodable, Sendable {
    var model: String?
    var usage: TokenUsage?
    // Only Wire interprets the finish reason from the selected choice.
    var interruption: ReplyInterruption?
    private enum CodingKeys: String, CodingKey { case model, usage }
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
            if !entry.photoIDs.isEmpty { result += "[Attached photos: \(entry.photoIDs.count)]\n\n" }
            if let file=entry.upload {result += "[Attached file: " + file.name + "]\n\n"}; result += entry.text
            if let note = entry.note { result += "\n\n> " + note }
            result += "\n\n"
        }
        return result
    }
}
