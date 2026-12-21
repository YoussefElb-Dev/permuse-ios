import Foundation
import XCTest
@testable import PermuseCore

private actor AssistantPluginScript: AssistantPluginTransport {
    enum Scenario { case normal, unsupported, cursorLoop, expired }
    private let scenario: Scenario
    private(set) var requests: [URLRequest] = []
    init(_ scenario: Scenario = .normal) { self.scenario = scenario }

    func send(_ request: URLRequest, id: String?) throws -> AssistantPluginReply {
        requests.append(request)
        if request.httpMethod == "DELETE" { return .init(result: Data(), session: nil) }
        let message = try AssistantPluginWire.object(request.httpBody ?? Data())
        let result: [String: Any]
        var session: String?
        switch message["method"] as? String {
        case "initialize":
            result = ["protocolVersion": scenario == .unsupported ? "unknown" : "2025-06-18", "capabilities": ["tools": [:] as [String: String]]]
            session = "session-1"
        case "notifications/initialized": return .init(result: Data(), session: nil)
        case "tools/list":
            let next = (message["params"] as? [String: String])?["cursor"]
            var page: [String: Any] = ["tools": [["name": next == nil ? "lookup" : "scale", "inputSchema": ["type": "object"]]]]
            if next == nil || scenario == .cursorLoop { page["nextCursor"] = "p2" }
            result = page
        case "tools/call":
            if scenario == .expired { throw AssistantPluginError("HTTP 404: session expired") }
            result = ["content": [["type": "text", "text": "42"]]]
        default: throw AssistantPluginError("Unexpected method in fixture")
        }
        return try .init(result: JSONSerialization.data(withJSONObject: result), session: session)
    }
}

final class AssistantPluginClientTests: XCTestCase {
    func testDiscoveryDoesNotCallToolsAndConfirmedCallUsesReviewedEndpointAndArguments() async throws {
        let script = AssistantPluginScript(), endpoint = try AssistantPluginEndpoint("https://one.example/mcp")
        let client = try await AssistantPluginClient.connect(to: endpoint, token: "demo-token", transport: script)
        XCTAssertEqual(client.tools.map(\.name), ["lookup", "scale"])
        let discovery = await script.requests
        let bodies = try discovery.map { try AssistantPluginWire.object(XCTUnwrap($0.httpBody)) }
        XCTAssertEqual(bodies.compactMap { $0["method"] as? String }, ["initialize", "notifications/initialized", "tools/list", "tools/list"])
        XCTAssertNil(bodies[1]["id"])
        XCTAssertEqual((bodies[3]["params"] as? [String: String])?["cursor"], "p2")
        XCTAssertNil(discovery[0].value(forHTTPHeaderField: "Mcp-Session-Id"))
        for request in discovery.dropFirst() {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Mcp-Session-Id"), "session-1")
            XCTAssertEqual(request.value(forHTTPHeaderField: "MCP-Protocol-Version"), "2025-06-18")
        }

        let call = try AssistantPluginInvocation(endpoint: endpoint, tool: client.tools[1], input: #"{"factor":2,"values":[21]}"#)
        let output = try await client.call(call)
        XCTAssertEqual(output.text, "42")
        let sent = await script.requests
        let last = try XCTUnwrap(sent.last), message = try AssistantPluginWire.object(XCTUnwrap(last.httpBody))
        XCTAssertEqual(message["method"] as? String, "tools/call")
        let params = try XCTUnwrap(message["params"] as? [String: Any])
        XCTAssertEqual(params["name"] as? String, call.name)
        XCTAssertEqual(try AssistantPluginWire.printJSON(XCTUnwrap(params["arguments"] as? [String: Any])), call.arguments)
        for req in sent {
            XCTAssertEqual(req.url, call.endpoint.url)
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer demo-token")
            XCTAssertEqual(req.value(forHTTPHeaderField: "Accept"), "application/json, text/event-stream")
            XCTAssertFalse(String(decoding: req.httpBody ?? Data(), as: UTF8.self).contains("demo-token"))
        }
        let ids = try sent.compactMap { try AssistantPluginWire.object(XCTUnwrap($0.httpBody))["id"] as? String }
        XCTAssertEqual(Set(ids).count, sent.count - 1)

        try await client.disconnect()
        let lastRequest = await script.requests.last
        XCTAssertEqual(lastRequest?.httpMethod, "DELETE")
        XCTAssertEqual(lastRequest?.value(forHTTPHeaderField: "Mcp-Session-Id"), "session-1")
    }

    func testForeignDestinationAndUnknownToolNeverReachTransport() async throws {
        let script = AssistantPluginScript(), endpoint = try AssistantPluginEndpoint("https://server.example/mcp")
        let client = try await AssistantPluginClient.connect(to: endpoint, token: "", transport: script)
        let other = try AssistantPluginEndpoint("https://server.example/other")
        let unexpected = AssistantPluginTool(name: "unknown", detail: "", schema: "{}")
        for call in [try AssistantPluginInvocation(endpoint: other, tool: client.tools[0], input: "{}"),
                     try AssistantPluginInvocation(endpoint: endpoint, tool: unexpected, input: "{}")] {
            do { _ = try await client.call(call); XCTFail("Unexpected call") } catch is AssistantPluginError {}
        }
        let requests = await script.requests
        XCTAssertEqual(requests.count, 4)
        XCTAssertTrue(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    func testRejectsUnknownProtocolAndRepeatedPaginationCursor() async throws {
        let endpoint = try AssistantPluginEndpoint("https://server.example/mcp")
        for (mode, count) in [(AssistantPluginScript.Scenario.unsupported, 1), (.cursorLoop, 4)] {
            let script = AssistantPluginScript(mode)
            do { _ = try await AssistantPluginClient.connect(to: endpoint, token: "", transport: script); XCTFail("Bad handshake accepted") }
            catch is AssistantPluginError {}
            let requests = await script.requests
            XCTAssertEqual(requests.count, count)
        }
    }

    func testSessionFailureNeverReplaysCall() async throws {
        let script = AssistantPluginScript(.expired), endpoint = try AssistantPluginEndpoint("https://server.example/mcp")
        let client = try await AssistantPluginClient.connect(to: endpoint, token: "", transport: script)
        let call = try AssistantPluginInvocation(endpoint: endpoint, tool: client.tools[0], input: "{}")
        do { _ = try await client.call(call); XCTFail("Expired session accepted") } catch is AssistantPluginError {}
        let requests = await script.requests
        XCTAssertEqual(requests.count, 5)
    }
}
