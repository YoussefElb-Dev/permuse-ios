import Foundation
import XCTest
@testable import PermuseCore

final class AssistantPluginSchemaTests: XCTestCase {
    private let schema = #"{"type":"object","required":["q","n","live"],"additionalProperties":false,"properties":{"q":{"type":"string"},"n":{"type":"integer"},"live":{"type":"boolean"},"scale":{"type":"number"},"mode":{"enum":["tiny",2,false]},"skip":{"type":"string"}}}"#

    func testGuidedValuesKeepTypesAndOmitUnsetFields() throws {
        let form = try XCTUnwrap(AssistantPluginSchema(schema))
        let json = try form.arguments(["q": "001", "n": "-2", "live": "false", "scale": "1.5", "mode": "2"])
        struct Args: Decodable { let q: String; let n: Int; let live: Bool; let scale: Double; let mode: Int; let skip: String? }
        let args = try JSONDecoder().decode(Args.self, from: Data(json.utf8))
        XCTAssertEqual(args.q, "001"); XCTAssertEqual(args.n, -2); XCTAssertFalse(args.live)
        XCTAssertEqual(args.scale, 1.5); XCTAssertEqual(args.mode, 2); XCTAssertNil(args.skip)
        XCTAssertThrowsError(try form.arguments(["q": "test", "n": "2"])) // required boolean is unset, not false
        XCTAssertThrowsError(try form.arguments(["q": "test", "n": "1.5", "live": "true"]))
    }

    func testRawCannotBypassSupportedRequiredTypesOrEnum() throws {
        let endpoint = try AssistantPluginEndpoint("https://example.org/mcp"), tool = AssistantPluginTool(name: "check", detail: "", schema: schema)
        for raw in [#"{"q":"a","n":1}"#, #"{"q":"a","n":false,"live":true}"#, #"{"q":"a","n":1,"live":0}"#,
                    #"{"q":"a","n":1,"live":true,"mode":"2"}"#, #"{"q":"a","n":1,"live":true,"extra":1}"#] {
            XCTAssertThrowsError(try AssistantPluginInvocation(endpoint: endpoint, tool: tool, input: raw))
        }
        XCTAssertNoThrow(try AssistantPluginInvocation(endpoint: endpoint, tool: tool, input: #"{"q":"a","n":1,"live":false,"mode":"tiny"}"#))
    }

    func testComplexSchemaFallsBackAndPreservesNestedJSON() throws {
        let complex = #"{"type":"object","properties":{"items":{"type":"array","items":{"type":"string"}}}}"#
        XCTAssertNil(AssistantPluginSchema(complex))
        let tool = AssistantPluginTool(name: "nested", detail: "", schema: complex)
        let call = try AssistantPluginInvocation(endpoint: AssistantPluginEndpoint("https://example.org/mcp"), tool: tool, input: #"{"items":["a","b"]}"#)
        XCTAssertEqual(try AssistantPluginWire.object(Data(call.arguments.utf8))["items"] as? [String], ["a", "b"])
    }
}
