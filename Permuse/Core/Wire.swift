import Foundation

public enum Role: String, Codable, Sendable { case user, assistant }
public struct ImageAttachment: Codable, Equatable, Identifiable, Sendable {
    public static let maxBytes = 1_000_000
    public static let maxPerTurn = 4
    public let id: UUID
    public let data: Data
    public let mimeType: String

    public init(id: UUID = UUID(), data: Data, mimeType: String = "image/jpeg") {
        self.id = id
        self.data = data
        self.mimeType = mimeType
    }
}

public struct Turn: Encodable, Equatable, Sendable {
    public let role: Role
    public let content: String
    public let images: [ImageAttachment]

    public init(role: Role, content: String, images: [ImageAttachment] = []) {
        self.role = role
        self.content = content
        self.images = images
    }

    private enum CodingKeys: String, CodingKey { case role, content }
    private struct ContentPart: Encodable {
        let type: String
        var text: String?
        var image_url: ImageURL?
        struct ImageURL: Encodable { let url: String }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(role, forKey: .role)
        guard !images.isEmpty else {
            try container.encode(content, forKey: .content)
            return
        }
        var parts = [ContentPart]()
        if !content.isEmpty { parts.append(ContentPart(type: "text", text: content, image_url: nil)) }
        parts += images.map { image in
            ContentPart(type: "image_url", text: nil,
                        image_url: .init(url: "data:\(image.mimeType);base64,\(image.data.base64EncodedString())"))
        }
        try container.encode(parts, forKey: .content)
    }
}
public enum Delta: Equatable { case piece(String, finished: Bool), interrupted(String, PortalError), end }
public enum Wire {
    public static let maxRequestBytes = 16 * 1024 * 1024
    private struct Entry: Decodable { let id: String }
    private struct Catalog: Decodable { let data: [Entry] }
    private struct Payload: Decodable {
        struct Fragment: Decodable { let content: String? }
        struct Choice: Decodable { let delta: Fragment?; let message: Fragment?; let finish_reason: String? }
        struct Failure: Decodable {}
        let choices: [Choice]?; let error: Failure?
    }
    public static func models(_ data: Data) throws -> [String] {
        guard let list = try? JSONDecoder().decode(Catalog.self, from: data) else { throw PortalError.badCatalog }
        let unique = Set(list.data.map { $0.id.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        guard !unique.isEmpty else { throw PortalError.badCatalog }
        return unique.sorted()
    }
    public static func event(_ text: String) throws -> Delta {
        if text.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]" { return .end }
        guard let result = try? JSONDecoder().decode(Payload.self, from: Data(text.utf8)) else { throw PortalError.badReply }
        if result.error != nil { throw PortalError.serverEvent }
        guard let choices = result.choices else { throw PortalError.badReply }
        let reason = choices.first?.finish_reason, text = choices.first?.delta?.content ?? ""
        if let problem = finishError(reason) { return .interrupted(text, problem) }
        return .piece(text, finished: reason == "stop")
    }
    private static func finishError(_ reason: String?) -> PortalError? {
        switch reason {
        case nil, "stop": return nil
        case "length": return .truncated
        case "content_filter": return .filtered
        default: return .badReply
        }
    }
    static func fullResult(_ data: Data) throws -> (text: String, problem: PortalError?) {
        guard let result = try? JSONDecoder().decode(Payload.self, from: data) else { throw PortalError.badReply }
        if result.error != nil { throw PortalError.serverEvent }
        guard let choice = result.choices?.first else { throw PortalError.emptyReply }
        let problem = finishError(choice.finish_reason)
        guard let text = choice.message?.content, !text.isEmpty else { throw problem ?? PortalError.emptyReply }
        return (text, problem)
    }
    public static func full(_ data: Data) throws -> String {
        let (text, problem) = try fullResult(data)
        if let problem { throw problem }
        return text
    }
    public static func catalog(base: URL, key: String) -> URLRequest {
        var r = URLRequest(url: base.appendingPathComponent("models")); r.timeoutInterval = 30
        r.setValue("application/json", forHTTPHeaderField: "Accept"); authorize(&r, key); return r
    }
    public static func chat(base: URL, key: String, model: String, messages: [Turn], stream: Bool) throws -> URLRequest {
        try checkContext(messages)
        struct Body: Encodable { var model: String; var messages: [Turn]; var stream: Bool }
        var r = URLRequest(url: base.appendingPathComponent("chat").appendingPathComponent("completions")); r.httpMethod = "POST"; r.timeoutInterval = 120
        r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue(stream ? "text/event-stream, application/json" : "application/json", forHTTPHeaderField: "Accept")
        authorize(&r, key)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let body = try encoder.encode(Body(model: model, messages: messages, stream: stream))
        guard body.count <= maxRequestBytes else { throw PortalError.contextTooLarge }
        r.httpBody = body
        return r
    }
    /// Reject obviously oversized requests before allocating data URIs or a serialized body.
    static func checkContext(_ messages: [Turn]) throws {
        var remaining = maxRequestBytes
        func charge(_ count: Int) throws {
            guard count <= remaining else { throw PortalError.contextTooLarge }
            remaining -= count
        }
        for turn in messages {
            try charge(turn.content.utf8.count)
            guard turn.images.isEmpty || (turn.role == .user && turn.images.count <= ImageAttachment.maxPerTurn) else { throw PortalError.invalidImage }
            for image in turn.images {
                guard image.mimeType == "image/jpeg", !image.data.isEmpty, image.data.count <= ImageAttachment.maxBytes else { throw PortalError.invalidImage }
                try charge(4 * ((image.data.count + 2) / 3))
            }
        }
    }
    private static func authorize(_ request: inout URLRequest, _ key: String) {
        if !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
    }
}

/// Collect UTF-8 bytes before decoding, including when a scalar straddles TCP chunks.
/// Empty lines dispatch an SSE frame; comments and non-data fields are ignored.
public struct EventFrames {
    private var line = Data(), fields: [String] = [], fieldBytes = 0
    private var skipsLF = false
    public init() {}
    public mutating func push(_ byte: UInt8) throws -> String? {
        if skipsLF {
            skipsLF = false
            if byte == 10 { return nil }
        }
        if byte == 13 {
            skipsLF = true
            return try endLine()
        }
        if byte == 10 { return try endLine() }
        if line.count >= 256 * 1024 { throw PortalError.tooLarge }
        line.append(byte)
        return nil
    }
    private mutating func endLine() throws -> String? {
        defer { line.removeAll(keepingCapacity: true) }
        if line.isEmpty { return dispatch() }
        guard let s = String(data: line, encoding: .utf8) else { throw PortalError.badReply }
        guard s == "data" || s.hasPrefix("data:") else { return nil }
        let raw = s.dropFirst(min(5, s.count)); let value = raw.first == " " ? raw.dropFirst() : raw
        fieldBytes += value.utf8.count + 1; guard fieldBytes <= 256 * 1024 else { throw PortalError.tooLarge }
        fields.append(String(value)); return nil
    }
    public mutating func finish() throws -> String? {
        if !line.isEmpty, let value = try endLine() { return value }
        return dispatch()
    }
    private mutating func dispatch() -> String? {
        defer { fields.removeAll(keepingCapacity: true); fieldBytes = 0 }
        return fields.isEmpty ? nil : fields.joined(separator: "\n")
    }
}
