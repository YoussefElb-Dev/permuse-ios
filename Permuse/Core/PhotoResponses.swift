import Foundation

/// A provider can accept photos through Responses even if its Chat Completions
/// adapter ignores them. Replay only the reviewed turns, with no server-side chain.
enum PhotoResponses {
    static func request(base: URL, key: String, model: String, turns: [Turn], effort: ReasoningEffort?) throws -> URLRequest {
        struct Part: Encodable {
            let type: String
            var text: String?
            var image_url: String?
            var filename: String?
            var file_data: String?
        }
        struct Input: Encodable {
            let role: Role
            let content: [Part]
        }
        struct Body: Encodable {
            let model: String
            let input: [Input]
            let reasoning: [String: ReasoningEffort]?
            let stream = false
            let store = false
        }
        let input = try turns.map { turn -> Input in
            var parts: [Part] = []
            if !turn.content.isEmpty {
                parts.append(Part(type: turn.role == .assistant ? "output_text" : "input_text", text: turn.content))
            }
            for attachment in turn.attachmentParts {
                guard turn.role == .user else { throw ProviderSetupDiagnostic.Failure.unsupportedFeature }
                switch attachment {
                case .image(let url): parts.append(Part(type: "input_image", image_url: url))
                case .file(let name, let url): parts.append(Part(type: "input_file", filename: name, file_data: url))
                }
            }
            guard !parts.isEmpty else { throw PortalError.badReply }
            return Input(role: turn.role, content: parts)
        }
        var request = URLRequest(url: base.appendingPathComponent("responses"))
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        Wire.authorize(&request, key)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        request.httpBody = try encoder.encode(Body(model: model, input: input, reasoning: effort.map { ["effort": $0] }))
        return request
    }

    static func parse(_ data: Data) throws -> (String, ReplyInfo) {
        struct Response: Decodable {
            struct Incomplete: Decodable { let reason: String }
            struct Failure: Decodable {}
            struct Usage: Decodable { let input_tokens, output_tokens, total_tokens: Int? }
            struct Item: Decodable {
                struct Part: Decodable { let type: String; let text, refusal: String? }
                let type: String
                let role: String?
                let content: [Part]?
            }
            let status: String?
            let model: String?
            let error: Failure?
            let incomplete_details: Incomplete?
            let usage: Usage?
            let output: [Item]?
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { throw PortalError.badReply }
        guard response.error == nil, response.status != "failed" else { throw PortalError.serverEvent }
        var info = ReplyInfo(model: response.model)
        if let usage = response.usage {
            info.usage = TokenUsage(prompt_tokens: usage.input_tokens, completion_tokens: usage.output_tokens, total_tokens: usage.total_tokens)
        }
        switch response.status {
        case "completed": break
        case "incomplete":
            switch response.incomplete_details?.reason {
            case "max_output_tokens": info.interruption = .length
            case "content_filter": info.interruption = .contentFilter
            default: throw PortalError.unfinished
            }
        case nil: throw PortalError.badReply
        default: throw PortalError.unfinished
        }
        var fragments: [String] = []
        for item in response.output ?? [] where item.type == "message" && item.role == "assistant" {
            for part in item.content ?? [] {
                if part.type == "output_text", let text = part.text { fragments.append(text) }
                if part.type == "refusal", let refusal = part.refusal { fragments.append(refusal) }
            }
        }
        let text = fragments.joined(separator: "\n")
        guard !text.isEmpty || info.interruption != nil else { throw PortalError.emptyReply }
        return (text, info)
    }
}
