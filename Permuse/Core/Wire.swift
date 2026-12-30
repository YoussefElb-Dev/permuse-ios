import Foundation

/// nil means Auto: leave the parameter out and let the provider decide.
public enum ReasoningEffort: String, CaseIterable, Codable, Sendable {
    case low, medium, high
    var title: String { rawValue.capitalized }
}

public enum Role: String, Codable, Sendable { case user, assistant, system }
public struct UploadContent: Codable, Equatable, Sendable {
    public var name: String; public var mime: String; public var data: Data

    // Normalize explicit MIME types and sniff real image bytes so chat image parts
    // always carry an accurate media type instead of falling back to file parts.
    static func normalizedMime(_ mime: String) -> String {
        mime.split(separator: ";", maxSplits: 1).first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? ""
    }
    static func imageType(_ mime: String) -> String? {
        let normalized = normalizedMime(mime)
        switch normalized {
        case "image/jpeg", "image/jpg", "image/pjpeg": return "image/jpeg"
        case "image/png", "image/x-png": return "image/png"
        case "image/webp", "image/gif": return normalized
        default: return nil
        }
    }
    static func sniffImageMime(_ data: Data) -> String? {
        let bytes = Array(data.prefix(12))
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF { return "image/jpeg" }
        if bytes.count >= 8, Array(bytes.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] { return "image/png" }
        if bytes.count >= 4, bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38 { return "image/gif" }
        if bytes.count >= 12, bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 { return "image/webp" }
        return nil
    }
    var imageMIME: String? { Self.sniffImageMime(data) ?? Self.imageType(mime) }
    var isImage: Bool {
        Self.sniffImageMime(data) != nil || Self.looksLikeRasterImage(mime: mime, filename: name)
    }
    static func looksLikeRasterImage(mime: String, filename: String) -> Bool {
        let normalized = normalizedMime(mime)
        if normalized == "image/svg+xml" { return false }
        if normalized.hasPrefix("image/") { return true }
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "webp", "gif", "heic", "heif", "tif", "tiff", "bmp", "avif", "jxl", "mpo"].contains(ext)
    }
}
public struct Turn: Codable, Equatable, Sendable {
    public let role: Role
    public let content: String
    public var file: UploadContent?
    public var images: [Data]
    var imageUpload: UploadContent? {
        guard let file, file.imageMIME != nil else { return nil }
        return file
    }

    enum AttachmentPart {
        case image(String)
        case file(name: String, dataURL: String)
    }

    // Both endpoints must receive the same bytes and attachment order.
    var attachmentParts: [AttachmentPart] {
        func dataURL(_ bytes: Data, _ mime: String) -> String {
            "data:" + mime + ";base64," + bytes.base64EncodedString()
        }
        var result = images.map { AttachmentPart.image(dataURL($0, UploadContent.sniffImageMime($0) ?? "image/jpeg")) }
        if let file {
            if let mime = file.imageMIME {
                result.append(.image(dataURL(file.data, mime)))
            } else {
                result.append(.file(name: file.name, dataURL: dataURL(file.data, file.mime)))
            }
        }
        return result
    }

    var imageCount: Int { images.count + (imageUpload == nil ? 0 : 1) }
    var imageBytes: Int { images.reduce(imageUpload?.data.count ?? 0) { $0 + $1.count } }

    public var image: Data? {
        get { images.first }
        set { images = newValue.map { [$0] } ?? [] }
    }
    public init(role: Role, content: String, image: Data? = nil, images: [Data] = [], file: UploadContent? = nil) {
        self.file = file; self.role = role; self.content = content
        self.images = images.isEmpty ? image.map { [$0] } ?? [] : images
    }
}
public enum ReplyInterruption: String, Codable, Sendable { case length, contentFilter = "content_filter" }
public enum Delta: Equatable { case piece(String, finished: Bool), interrupted(String, ReplyInterruption), end }
public enum Wire {
    private struct Payload: Decodable {
        struct Fragment: Decodable { let content: String? }
        struct Choice: Decodable {
            let delta: Fragment?; let message: Fragment?; let finish_reason: String?
            var interruption: ReplyInterruption? { finish_reason.flatMap(ReplyInterruption.init(rawValue:)) }
        }
        struct Failure: Decodable {}
        let choices: [Choice]?; let error: Failure?
    }
    public static func models(_ data: Data) throws -> [String] {
        try modelCatalog(data).models
    }
    public static func event(_ text: String) throws -> Delta {
        if text.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]" { return .end }
        guard let result = try? JSONDecoder().decode(Payload.self, from: Data(text.utf8)) else { throw PortalError.badReply }
        if result.error != nil { throw PortalError.serverEvent }
        guard let choices = result.choices else { throw PortalError.badReply }
        let choice = choices.first, text = choice?.delta?.content ?? ""
        if let reason = choice?.interruption { return .interrupted(text, reason) }
        return .piece(text, finished: choice?.finish_reason != nil)
    }
    public static func full(_ data: Data) throws -> String { try fullReply(data).text }
    static func fullReply(_ data: Data) throws -> (text: String, interruption: ReplyInterruption?) {
        guard let result = try? JSONDecoder().decode(Payload.self, from: data) else { throw PortalError.badReply }
        if result.error != nil { throw PortalError.serverEvent }
        let choice = result.choices?.first, text = choice?.message?.content ?? ""
        let reason = choice?.interruption
        guard !text.isEmpty || reason != nil else { throw PortalError.emptyReply }
        return (text, reason)
    }
    public static func catalog(base: URL, key: String) -> URLRequest {
        var r = URLRequest(url: base.appendingPathComponent("models")); r.timeoutInterval = 30
        r.setValue("application/json", forHTTPHeaderField: "Accept"); authorize(&r, key); return r
    }
    public static func chat(base: URL, key: String, model: String, messages: [Turn], stream: Bool, effort: ReasoningEffort? = nil, requestUsage: Bool = false) throws -> URLRequest {
        struct Body: Encodable {
            let model: String; let messages: [MessageBody]; let stream: Bool; let reasoning_effort: ReasoningEffort?; let stream_options: [String:Bool]?
        }
        var r = URLRequest(url: base.appendingPathComponent("chat").appendingPathComponent("completions")); r.httpMethod = "POST"; r.timeoutInterval = 120
        r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue(stream ? "text/event-stream, application/json" : "application/json", forHTTPHeaderField: "Accept")
        authorize(&r, key)
        // Avoid expanding base64 data URLs with thousands of escaped slashes.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        r.httpBody = try encoder.encode(Body(model: model, messages: messages.map(MessageBody.init),
                                            stream: stream, reasoning_effort: effort,
                                            stream_options: stream && requestUsage ? ["include_usage": true] : nil))
        return r
    }
    private struct MessageBody: Encodable {
        let turn: Turn
        enum Keys: CodingKey { case role, content }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self); try c.encode(turn.role, forKey: .role)
            guard !turn.images.isEmpty || turn.file != nil else { try c.encode(turn.content,forKey:.content); return }
            struct Part: Encodable { let type: String; var text: String?; var image_url: [String:String]?; var file: [String:String]? }
            var parts = turn.content.isEmpty ? [] : [Part(type:"text",text:turn.content)]
            for attachment in turn.attachmentParts {
                switch attachment {
                case .image(let url): parts.append(Part(type: "image_url", image_url: ["url": url]))
                case .file(let name, let url): parts.append(Part(type: "file", file: ["filename": name, "file_data": url]))
                }
            }
            try c.encode(parts,forKey:.content)
        }
    }
    static func authorize(_ request: inout URLRequest, _ key: String) {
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
