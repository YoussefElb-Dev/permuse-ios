import Foundation

struct AssistantPluginReply: Sendable {
    let result: Data
    let session: String?
}

protocol AssistantPluginTransport: Sendable {
    func send(_ request: URLRequest, id: String?) async throws -> AssistantPluginReply
}

struct AssistantPluginHTTP: AssistantPluginTransport {
    var configuration: @Sendable () -> URLSessionConfiguration = { .ephemeral }

    func send(_ request: URLRequest, id: String?) async throws -> AssistantPluginReply {
        try RequestPolicy.checkNetwork()
        let config = configuration()
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.url == request.url else { throw AssistantPluginError("Unexpected plugin response destination.") }
            let deleting = request.httpMethod == "DELETE"
            if deleting, http.statusCode == 405 { return .init(result: Data(), session: nil) }
            try Self.checkStatus(http.statusCode)
            let sid = http.value(forHTTPHeaderField: "Mcp-Session-Id")
            try AssistantPluginWire.validateSession(sid)
            guard let id else {
                guard deleting || http.statusCode == 202 || http.statusCode == 204 else { throw AssistantPluginError("The server did not acknowledge the initialized notification.") }
                return .init(result: Data(), session: sid)
            }
            guard http.expectedContentLength <= Int64(AssistantPluginWire.responseLimit) else { throw AssistantPluginError("The plugin response exceeds 512 KiB.") }
            switch http.mimeType?.lowercased() {
            case "text/event-stream":
                var events = AssistantPluginEvents()
                for try await byte in bytes {
                    if let frame = try events.push(byte), !frame.isEmpty, let result = try AssistantPluginWire.response(frame, id: id) {
                        try Task.checkCancellation()
                        return .init(result: result, session: sid)
                    }
                }
            case "application/json":
                var data = Data()
                for try await byte in bytes {
                    guard data.count < AssistantPluginWire.responseLimit else { throw AssistantPluginError("The plugin response exceeded 512 KiB.") }
                    data.append(byte)
                }
                try Task.checkCancellation()
                if let result = try AssistantPluginWire.response(data, id: id) { return .init(result: result, session: sid) }
            default: throw AssistantPluginError("Expected application/json or text/event-stream from the MCP endpoint.")
            }
            throw AssistantPluginError("Connection ended before the server returned a matching result.")
        } onCancel: { session.invalidateAndCancel() }
    }

    static func checkStatus(_ code: Int) throws {
        switch code {
        case 200..<300: return
        case 300..<400: throw AssistantPluginError("Redirect blocked. Enter the server’s final HTTPS address.")
        case 401, 403: throw AssistantPluginError("Access denied. Check the bearer token and its permissions, then reconnect.")
        case 404: throw AssistantPluginError("Endpoint or session not found. Check the address and reconnect.")
        case 429: throw AssistantPluginError("The server rate limit was reached. Try again later.")
        default: throw AssistantPluginError("The server returned HTTP \(code).")
        }
    }
}

/// One immutable, endpoint-bound connection. No automatic tool calls, reconnection or replay.
struct AssistantPluginClient: Sendable {
    let endpoint: AssistantPluginEndpoint
    let tools: [AssistantPluginTool]
    let version: String
    private let sessionID: String?
    private let token: String
    private let transport: any AssistantPluginTransport
    var usesToken: Bool { !token.isEmpty }

    static func connect(to endpoint: AssistantPluginEndpoint, token: String, transport: any AssistantPluginTransport = AssistantPluginHTTP()) async throws -> Self {
        try AssistantPluginWire.validateToken(token)
        let initial = try await post("initialize", params: ["protocolVersion": AssistantPluginWire.versions[0], "capabilities": [:] as [String: String],
            "clientInfo": ["name": "Permuse", "version": "1"]], endpoint: endpoint, token: token, version: nil, sid: nil, transport: transport)
        let hello = try AssistantPluginWire.object(initial.result)
        guard let version = hello["protocolVersion"] as? String, AssistantPluginWire.versions.contains(version) else { throw AssistantPluginError("The server chose an unsupported MCP protocol version.") }
        guard let capabilities = hello["capabilities"] as? [String: Any], capabilities["tools"] is [String: Any] else { throw AssistantPluginError("This MCP server does not advertise tools.") }
        try AssistantPluginWire.validateSession(initial.session)
        _ = try await post("notifications/initialized", params: nil, endpoint: endpoint, token: token, version: version, sid: initial.session, transport: transport, notification: true)
        var catalog: [AssistantPluginTool] = [], cursor: String?, seen = Set<String>(), names = Set<String>()
        for _ in 0..<8 {
            let page = try await post("tools/list", params: cursor.map { ["cursor": $0] }, endpoint: endpoint, token: token, version: version, sid: initial.session, transport: transport)
            let result = try AssistantPluginWire.object(page.result)
            guard let rows = result["tools"] as? [[String: Any]], rows.count <= 128 - catalog.count else { throw AssistantPluginError("Expected a catalog of at most 128 tools.") }
            for row in rows {
                let tool = try AssistantPluginWire.tool(row)
                guard names.insert(tool.name).inserted else { throw AssistantPluginError("The server returned duplicate tool names.") }
                catalog.append(tool)
            }
            if result["nextCursor"] == nil || result["nextCursor"] is NSNull {
                return Self(endpoint: endpoint, tools: catalog, version: version, sessionID: initial.session, token: token, transport: transport)
            }
            guard let next = result["nextCursor"] as? String, !next.isEmpty, next.utf8.count <= 2048, seen.insert(next).inserted else { throw AssistantPluginError("The server returned an invalid or repeated catalog cursor.") }
            cursor = next
        }
        throw AssistantPluginError("The catalog exceeds eight pages. Use a smaller tool catalog.")
    }

    func call(_ invocation: AssistantPluginInvocation) async throws -> AssistantPluginOutput {
        guard invocation.endpoint == endpoint, tools.contains(where: { $0.name == invocation.name }) else { throw AssistantPluginError("The reviewed tool does not belong to this connection.") }
        let args = try AssistantPluginWire.object(Data(invocation.arguments.utf8))
        let reply = try await Self.post("tools/call", params: ["name": invocation.name, "arguments": args], endpoint: endpoint, token: token, version: version, sid: sessionID, transport: transport)
        return try AssistantPluginWire.output(AssistantPluginWire.object(reply.result))
    }

    func disconnect() async throws {
        guard let sessionID else { return } // A stateless server has no session to terminate.
        var request = Self.request(to: endpoint, token: token, version: version, sid: sessionID)
        request.httpMethod = "DELETE"
        _ = try await transport.send(request, id: nil)
    }

    private static func post(_ method: String, params: [String: Any]?, endpoint: AssistantPluginEndpoint, token: String, version: String?, sid: String?, transport: any AssistantPluginTransport, notification: Bool = false) async throws -> AssistantPluginReply {
        try Task.checkCancellation()
        let id: String? = notification ? nil : UUID().uuidString
        var message: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let id { message["id"] = id }
        if let params { message["params"] = params }
        var request = Self.request(to: endpoint, token: token, version: version, sid: sid)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: message, options: [.sortedKeys])
        guard (request.httpBody?.count ?? 0) <= AssistantPluginWire.requestLimit else { throw AssistantPluginError("The plugin request is too large.") }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let reply = try await transport.send(request, id: id)
        try Task.checkCancellation()
        if version != nil, let received = reply.session, received != sid { throw AssistantPluginError("The server changed the MCP session. Reconnect to continue.") }
        return reply
    }

    private static func request(to endpoint: AssistantPluginEndpoint, token: String, version: String?, sid: String?) -> URLRequest {
        var request = URLRequest(url: endpoint.url)
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let version { request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version") }
        if let sid { request.setValue(sid, forHTTPHeaderField: "Mcp-Session-Id") }
        return request
    }
}
