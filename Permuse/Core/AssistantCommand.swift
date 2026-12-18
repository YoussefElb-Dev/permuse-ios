import Foundation

enum AssistantDestination: String, CaseIterable, Identifiable {
    case images, skills, plugins, voice, web, canvas, preview, capabilities
    var id: String { rawValue }
    var title: String {
        switch self {
        case .images: return "Images"
        case .skills: return "Skills & memory"
        case .plugins: return "Plugins"
        case .voice: return "Voice conversation"
        case .web: return "Search the web"
        case .canvas: return "Writing canvas"
        case .preview: return "Send preview"
        case .capabilities: return "Capabilities"
        }
    }
    var icon: String {
        switch self {
        case .images: return "photo.on.rectangle"
        case .skills: return "wand.and.stars"
        case .plugins: return "puzzlepiece.extension"
        case .voice: return "waveform"
        case .web: return "globe"
        case .canvas: return "pencil.and.outline"
        case .preview: return "eye"
        case .capabilities: return "checklist"
        }
    }
    var detail: String {
        switch self {
        case .images: return "Generate an image or edit a photo."
        case .skills: return "Give this chat a skill and choose what it remembers."
        case .plugins: return "Run a local tool or connect an MCP server."
        case .voice: return "Speak, listen and interrupt the reply."
        case .web: return "Ask a current question and open its sources."
        case .canvas: return "Write, revise a paragraph and compare the change."
        case .preview: return "Choose what goes into your next chat message."
        case .capabilities: return "See what works locally and what needs a provider."
        }
    }
    var command: String {
        switch self { case .images: return "/image"; case .skills: return "/skills"; case .plugins: return "/plugins"; case .voice: return "/voice"; case .web: return "/search"; case .canvas: return "/canvas"; case .preview: return "/preview"; case .capabilities: return "/help" }
    }
}

struct AssistantCommand: Equatable {
    let destination: AssistantDestination
    let input: String
    static func parse(_ draft: String) -> Self? {
        let text = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.first == "/" else { return nil }
        let token = text.prefix(while:{ !$0.isWhitespace }).lowercased()
        guard let destination = AssistantDestination.allCases.first(where:{ $0.command == token }) else { return nil }
        let input = String(text.dropFirst(token.count)).trimmingCharacters(in:.whitespacesAndNewlines)
        guard input.isEmpty || [.images,.web,.canvas].contains(destination) else { return nil }
        return .init(destination:destination,input:input)
    }
    static func parse(_ draft: String, hasAttachments: Bool) -> Self? {
        guard !hasAttachments else { return nil }
        return parse(draft)
    }
}
