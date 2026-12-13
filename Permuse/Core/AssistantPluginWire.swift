import Foundation

struct AssistantPluginError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct AssistantPluginEndpoint: Hashable, Sendable {
    let url: URL

    init(_ input: String) throws {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= 2048, value.utf8.allSatisfy({ (33...126).contains($0) && $0 != 92 }),
              var parts = URLComponents(string: value), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty,
              host.utf8.allSatisfy({ AssistantPluginWire.asciiAlphaNumeric($0) || ".-:[]".utf8.contains($0) }),
              parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !parts.path.contains("\\"), !parts.path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw AssistantPluginError("Enter the final HTTPS MCP address, including its path. Leave out credentials, queries, and fragments.") }
        parts.scheme = "https"
        parts.host = host.lowercased()
        guard let url = parts.url, url.absoluteString.utf8.count <= 2048 else { throw AssistantPluginError("The endpoint address is invalid or too long.") }
        self.url = url
    }
}

struct AssistantPluginTool: Identifiable, Sendable {
    let name: String
    let detail: String
    let schema: String
    var id: String { name }
}

/// The immutable arguments shown on the confirmation screen are the arguments sent on the wire.
struct AssistantPluginInvocation: Identifiable, Sendable {
    let id = UUID()
    let endpoint: AssistantPluginEndpoint
    let name: String
    let arguments: String

    init(endpoint: AssistantPluginEndpoint, tool: AssistantPluginTool, input: String) throws {
        guard input.utf8.count <= AssistantPluginWire.argumentLimit else { throw AssistantPluginError("Keep arguments under 16 KiB.") }
        let object = try AssistantPluginWire.object(Data(input.utf8))
        if let schema = AssistantPluginSchema(tool.schema) { try schema.validate(object) }
        self.endpoint = endpoint
        self.name = tool.name
        arguments = try AssistantPluginWire.printJSON(object)
        guard arguments.utf8.count <= AssistantPluginWire.requestLimit / 2 else { throw AssistantPluginError("These arguments are too large to review.") }
    }
}

struct AssistantPluginOutput: Identifiable, Sendable {
    let id = UUID()
    let text: String
    var isError = false
    var note: String? = nil
}

enum AssistantPluginWire {
    typealias Object = [String: Any]
    static let argumentLimit = 16 * 1024, requestLimit = 64 * 1024, responseLimit = 512 * 1024
    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26"]

    static func object(_ data: Data) throws -> Object {
        guard data.count <= responseLimit else { throw AssistantPluginError("The plugin response exceeded 512 KiB.") }
        // Bound nesting before handing untrusted JSON to Foundation or pretty-printing it.
        var depth = 0, quoted = false, escaped = false
        for c in data {
            if quoted {
                if escaped { escaped = false } else if c == 92 { escaped = true } else if c == 34 { quoted = false }
            } else if c == 34 { quoted = true }
            else if c == 91 || c == 123 { depth += 1; if depth > 32 { throw AssistantPluginError("The JSON is nested too deeply.") } }
            else if c == 93 || c == 125 { depth -= 1 }
        }
        guard let value = (try? JSONSerialization.jsonObject(with: data)) as? Object else {
            throw AssistantPluginError("Expected a JSON object, for example {} or {\"city\":\"Oslo\"}.")
        }
        return value
    }

    static func printJSON(_ value: Object) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    static func validateToken(_ token: String) throws {
        let allowed = "-._~+/=".utf8
        guard token.utf8.count <= 4096, token.utf8.allSatisfy({ asciiAlphaNumeric($0) || allowed.contains($0) }) else {
            throw AssistantPluginError("Use a bearer token up to 4096 characters, without spaces or line breaks.")
        }
    }

    static func validateSession(_ value: String?) throws {
        if let value, value.isEmpty || value.utf8.count > 512 || !value.utf8.allSatisfy({ (33...126).contains($0) }) {
            throw AssistantPluginError("The server returned an invalid session ID.")
        }
    }

    static func asciiAlphaNumeric(_ c: UInt8) -> Bool { (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) }

    /// Notifications may appear before the response in an SSE stream. Never answer a server request.
    static func response(_ data: Data, id: String) throws -> Data? {
        let message = try object(data)
        guard message["jsonrpc"] as? String == "2.0" else { throw AssistantPluginError("Expected a JSON-RPC 2.0 reply.") }
        if message["method"] is String, message["id"] == nil { return nil }
        guard message["method"] == nil, message["id"] as? String == id else {
            throw AssistantPluginError("The server sent a request or a response with the wrong ID. No server request was executed.")
        }
        if let error = message["error"] as? Object {
            let detail = String((error["message"] as? String ?? "Request failed.").prefix(350))
            throw AssistantPluginError("Plugin error: \(detail)")
        }
        guard let result = message["result"] as? Object else { throw AssistantPluginError("The MCP reply has no result object.") }
        return try JSONSerialization.data(withJSONObject: result)
    }

    static func tool(_ item: Object) throws -> AssistantPluginTool {
        guard let name = item["name"] as? String, (1...128).contains(name.utf8.count),
              name.utf8.allSatisfy({ asciiAlphaNumeric($0) || "_.-".utf8.contains($0) }),
              let schema = item["inputSchema"] as? Object, schema["type"] as? String == "object" else {
            throw AssistantPluginError("The server advertised an invalid tool name or input schema.")
        }
        let printed = try printJSON(schema)
        guard printed.utf8.count <= 32 * 1024 else { throw AssistantPluginError("A tool schema exceeds 32 KiB.") }
        return .init(name: name, detail: String((item["description"] as? String ?? "").prefix(1024)), schema: printed)
    }

    static func output(_ result: Object) throws -> AssistantPluginOutput {
        guard let blocks = result["content"] as? [Object] else { throw AssistantPluginError("Missing MCP result content. The tool may already have run.") }
        var parts: [String] = [], omitted = 0
        for block in blocks {
            if block["type"] as? String == "text", let text = block["text"] as? String, !text.isEmpty { parts.append(text) }
            else { omitted += 1 } // Never fetch a resource link or decode and run embedded content.
        }
        if let structured = result["structuredContent"] as? Object { parts.append(try printJSON(structured)) }
        var text = parts.joined(separator: "\n\n"), notes: [String] = []
        if text.utf8.count > 64 * 1024 {
            let bytes = text.utf8
            var end = bytes.index(bytes.startIndex, offsetBy: 64 * 1024)
            while bytes[end] & 0xc0 == 0x80 { bytes.formIndex(before: &end) }
            text = String(decoding: bytes[..<end], as: UTF8.self)
            notes.append("Only the first 64 KiB is shown.")
        }
        if omitted > 0 { notes.append("Omitted \(omitted) non-text or empty content item(s).") }
        if text.isEmpty { notes.append("No text to add to a draft.") }
        return .init(text: text, isError: result["isError"] as? Bool == true, note: notes.isEmpty ? nil : notes.joined(separator: " "))
    }
}

/// Incremental SSE framing: stop at the matching reply even when the server keeps the POST open.
struct AssistantPluginEvents {
    private var line = Data(), fields: [String] = [], event = "", afterCR = false, first = true, size = 0
    mutating func push(_ byte: UInt8) throws -> Data? {
        size += 1
        guard size <= AssistantPluginWire.responseLimit else { throw AssistantPluginError("The plugin stream exceeded 512 KiB.") }
        if byte == 10 && afterCR { afterCR = false; return nil }
        afterCR = byte == 13
        if byte != 10 && byte != 13 { line.append(byte); return nil }
        guard var string = String(data: line, encoding: .utf8) else { throw AssistantPluginError("The event stream is not UTF-8.") }
        if first, string.first == "\u{FEFF}" { string.removeFirst() }
        first = false
        line.removeAll(keepingCapacity: true)
        if string.isEmpty {
            defer { fields.removeAll(keepingCapacity: true); event = "" }
            guard !fields.isEmpty, event.isEmpty || event == "message" else { return nil }
            return Data(fields.joined(separator: "\n").utf8)
        }
        let pieces = string.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        var value = pieces.count == 2 ? pieces[1] : Substring()
        if value.first == " " { value = value.dropFirst() }
        if pieces.first == "data" { fields.append(String(value)) }
        if pieces.first == "event" { event = String(value) }
        return nil
    }
}
