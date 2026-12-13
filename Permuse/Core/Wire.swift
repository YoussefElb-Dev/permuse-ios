import Foundation

/// nil means Auto: leave the parameter out and let the provider decide.
public enum ReasoningEffort: String, CaseIterable, Codable, Sendable {
    case low, medium, high
    var title: String { rawValue.capitalized }
}

public enum Role: String, Codable, Sendable { case user, assistant }
public struct Turn: Codable, Equatable, Sendable {
    public let role: Role
    public let content: String
    public init(role: Role, content: String) { self.role = role; self.content = content }
}
public enum Delta: Equatable { case piece(String, finished: Bool), end }
public enum Wire {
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
        return .piece(choices.first?.delta?.content ?? "", finished: choices.first?.finish_reason != nil)
    }
    public static func full(_ data: Data) throws -> String {
        guard let result = try? JSONDecoder().decode(Payload.self, from: data) else { throw PortalError.badReply }
        if result.error != nil { throw PortalError.serverEvent }
        guard let text = result.choices?.first?.message?.content, !text.isEmpty else { throw PortalError.emptyReply }
        return text
    }
    public static func catalog(base: URL, key: String) -> URLRequest {
        var r = URLRequest(url: base.appendingPathComponent("models")); r.timeoutInterval = 30
        r.setValue("application/json", forHTTPHeaderField: "Accept"); authorize(&r, key); return r
    }
    public static func chat(base: URL, key: String, model: String, messages: [Turn], stream: Bool, effort: ReasoningEffort? = nil) throws -> URLRequest {
        struct Body: Encodable {
            let model: String; let messages: [Turn]; let stream: Bool; let reasoning_effort: ReasoningEffort?
        }
        var r = URLRequest(url: base.appendingPathComponent("chat").appendingPathComponent("completions")); r.httpMethod = "POST"; r.timeoutInterval = 120
        r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue(stream ? "text/event-stream, application/json" : "application/json", forHTTPHeaderField: "Accept")
        authorize(&r, key); r.httpBody = try JSONEncoder().encode(Body(model: model, messages: messages, stream: stream, reasoning_effort: effort)); return r
    }
    private static func authorize(_ request: inout URLRequest, _ key: String) {
        if !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
    }
}

/// Collect UTF-8 bytes before decoding, including when a scalar straddles TCP chunks.
/// Empty lines dispatch an SSE frame; comments and non-data fields are ignored.
public struct EventFrames {
    private var line = Data(), fields: [String] = [], fieldBytes = 0
    public init() {}
    public mutating func push(_ byte: UInt8) throws -> String? {
        guard byte == 10 else {
            if line.count >= 256 * 1024 { throw PortalError.tooLarge }
            line.append(byte); return nil
        }
        if line.last == 13 { line.removeLast() }
        defer { line.removeAll(keepingCapacity: true) }
        if line.isEmpty { return dispatch() }
        guard let s = String(data: line, encoding: .utf8) else { throw PortalError.badReply }
        guard s == "data" || s.hasPrefix("data:") else { return nil }
        let raw = s.dropFirst(min(5, s.count)); let value = raw.first == " " ? raw.dropFirst() : raw
        fieldBytes += value.utf8.count + 1; guard fieldBytes <= 256 * 1024 else { throw PortalError.tooLarge }
        fields.append(String(value)); return nil
    }
    public mutating func finish() throws -> String? {
        if !line.isEmpty, let value = try push(10) { return value }
        return dispatch()
    }
    private mutating func dispatch() -> String? {
        defer { fields.removeAll(keepingCapacity: true); fieldBytes = 0 }
        return fields.isEmpty ? nil : fields.joined(separator: "\n")
    }
}
