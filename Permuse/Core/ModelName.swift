import Foundation

/// Presentation only. Selection, storage and requests always use the full provider ID.
enum ModelName {
    private static let presets = [
        "gpt-6.2-sol": "GPT 6.2 Sol", "gpt-4o": "GPT 4o", "gpt-4o-mini": "GPT 4o Mini",
        "gpt-4-turbo": "GPT 4 Turbo", "deepseek-chat": "DeepSeek Chat", "deepseek-reasoner": "DeepSeek Reasoner"
    ]
    private static let spellings = [
        "gpt": "GPT", "oss": "OSS", "ai": "AI", "vl": "VL", "llm": "LLM",
        "deepseek": "DeepSeek", "chatgpt": "ChatGPT", "openai": "OpenAI", "llama": "Llama",
        "o1": "o1", "o3": "o3", "o4": "o4"
    ]

    static func display(_ id: String) -> String {
        let leaf = id.split(separator: "/").last.map(String.init) ?? id
        if let preset = presets[leaf.lowercased()] { return preset }
        let words = leaf.split { $0 == "-" || $0 == "_" }.map { part -> String in
            if let known = spellings[part.lowercased()] { return known }
            // Preserve version numbers, parameter sizes and intentional casing (e.g. Qwen3, 4o).
            if part.first?.isNumber == true || part.contains(where: { $0.isUppercase }) { return String(part) }
            return part.prefix(1).uppercased() + part.dropFirst()
        }
        return words.isEmpty ? id : words.joined(separator: " ")
    }

    static func matches(_ id: String, query: String) -> Bool {
        query.isEmpty || id.localizedCaseInsensitiveContains(query) || display(id).localizedCaseInsensitiveContains(query)
    }
}
