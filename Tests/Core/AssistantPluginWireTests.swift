import Foundation
import XCTest
@testable import PermuseCore

final class AssistantPluginWireTests: XCTestCase {
    func testRequiresExactHTTPSDestinationAndSafeHeaderValues() throws {
        XCTAssertEqual(try AssistantPluginEndpoint(" https://TOOLS.example:8443/team/mcp/ ").url.absoluteString, "https://tools.example:8443/team/mcp/")
        for bad in ["http://example.org/mcp", "https://user:secret@example.org", "https://example.org/mcp?token=x",
                    "https://example.org/#other", "https://example.org/team/../mcp", "https://example.org/%0a", "https://example.org\\other.org"] {
            XCTAssertThrowsError(try AssistantPluginEndpoint(bad), bad)
        }
        for bad in ["a\nb", "a\rb", "a b", String(repeating: "x", count: 4097)] { XCTAssertThrowsError(try AssistantPluginWire.validateToken(bad)) }
        for bad in ["", "bad\nheader", String(repeating: "s", count: 513)] { XCTAssertThrowsError(try AssistantPluginWire.validateSession(bad)) }
        XCTAssertNoThrow(try AssistantPluginWire.validateToken("ab.X_-~+/="))
        XCTAssertNoThrow(try AssistantPluginWire.validateSession(nil))
    }

    func testArgumentsMustBeAnObjectWithinSizeAndDepthBounds() throws {
        let endpoint = try AssistantPluginEndpoint("https://demo.example/mcp"), tool = AssistantPluginTool(name: "convert", detail: "", schema: "{}")
        for bad in ["null", "5", "[]", "not JSON", #"{"x":1"#, String(repeating: " ", count: 16385) + "{}",
                    #"{"x":"# + String(repeating: "[", count: 33) + "0" + String(repeating: "]", count: 33) + "}"] {
            XCTAssertThrowsError(try AssistantPluginInvocation(endpoint: endpoint, tool: tool, input: bad))
        }
        let brackets = String(repeating: "[", count: 100)
        XCTAssertNoThrow(try AssistantPluginInvocation(endpoint: endpoint, tool: tool, input: "{\"text\":\"\(brackets)\"}"))
    }

    func testOnlyTextAndStructuredDataBecomeDraftCandidates() throws {
        let result = try AssistantPluginWire.output(["isError": true, "content": [["type": "text", "text": "message"], ["type": "image", "data": "raw-image"],
            ["type": "resource_link", "uri": "https://untrusted.example/secret"]], "structuredContent": ["count": 3]])
        XCTAssertTrue(result.isError)
        XCTAssertTrue(result.text.contains("message"))
        XCTAssertTrue(result.text.contains("\"count\""))
        XCTAssertFalse(result.text.contains("untrusted"))
        XCTAssertFalse(result.text.contains("raw-image"))
        XCTAssertTrue(result.note?.contains("2 non-text") == true)
        let large = "a" + String(repeating: "🌵", count: 20_000)
        let bounded = try AssistantPluginWire.output(["content": [["type": "text", "text": large]]])
        XCTAssertLessThanOrEqual(bounded.text.utf8.count, 64 * 1024)
        XCTAssertTrue(large.hasPrefix(bounded.text))
        XCTAssertNotNil(bounded.note)
    }

    func testServerRequestsAndJSONRPCErrorsAreNotTreatedAsContent() {
        let messages = [#"{"jsonrpc":"2.0","id":"1","method":"sampling/createMessage"}"#,
                        #"{"jsonrpc":"2.0","id":"1","error":{"code":-32602,"message":"Invalid arguments"}}"#]
        for message in messages { XCTAssertThrowsError(try AssistantPluginWire.response(Data(message.utf8), id: "1")) }
        var stream = AssistantPluginEvents()
        XCTAssertThrowsError(try Data(repeating: 120, count: AssistantPluginWire.responseLimit + 1).forEach { _ = try stream.push($0) })
    }
}
