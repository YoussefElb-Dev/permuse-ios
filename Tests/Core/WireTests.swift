import Foundation
import XCTest
@testable import PermuseCore

final class WireTests: XCTestCase {
    func testRejectsUnsafeOrCompleteEndpoints() {
        for value in ["http://a.test/v1", "https://a.test/v1?key=redacted", "https://a.test/v1#f", "https://x:y@a.test/v1", "https://a.test/v1/chat/completions", "https://a.test/v1/models/"] {
            XCTAssertThrowsError(try Endpoint.base(value), value)
        }
    }
    func testCatalogDropsBlanksDuplicatesAndSorts() throws {
        let json = #"{"data":[{"id":"z"},{"id":"alpha"},{"id":" z "},{"id":""}]}"#
        XCTAssertEqual(try Wire.models(Data(json.utf8)), ["alpha", "z"])
        XCTAssertThrowsError(try Wire.models(Data(#"{"data":[]}"#.utf8)))
    }
    func testSSECommentsCRLFAndMultilineUnicode() throws {
        var parser = EventFrames()
        let event = ": ping\r\nevent: message\r\ndata: {\"choices\":[\r\ndata: {\"delta\":{\"content\":\"café 🎵\"}}]}\r\n\r\n"
        var payloads = [String]()
        for byte in event.utf8 { if let payload = try parser.push(byte) { payloads.append(payload) } }
        XCTAssertEqual(payloads.count, 1)
        XCTAssertEqual(try Wire.event(payloads[0]), .piece("café 🎵", finished: false))
    }
    func testDoneAndFinishReasonAndErrors() throws {
        XCTAssertEqual(try Wire.event("[DONE]"), .end)
        XCTAssertEqual(try Wire.event(#"{"choices":[{"delta":{},"finish_reason":"stop"}]}"#), .piece("", finished: true))
        XCTAssertThrowsError(try Wire.event(#"{"error":{"message":"private provider text"}}"#))
        XCTAssertThrowsError(try Wire.event("not json"))
        XCTAssertEqual(try Wire.event(#"{"choices":[{"delta":{"reasoning_content":"not answer text"}}]}"#), .piece("", finished: false))
    }
    func testStandardNonStreamingReply() throws {
        XCTAssertEqual(try Wire.full(Data(#"{"choices":[{"message":{"content":"Hello"}}]}"#.utf8)), "Hello")
        XCTAssertThrowsError(try Wire.full(Data(#"{"choices":[]}"#.utf8)))
    }
    func testChatRequestOnlyContainsRouteKeyAndConversation() throws {
        let route = try Endpoint.base("https://unit.test/api/v1/")
        let r = try Wire.chat(base: route, key: "fake-test-key", model: "lab/a", messages: [.init(role: .user, content: "Hi")], stream: true)
        XCTAssertEqual(r.url?.absoluteString, "https://unit.test/api/v1/chat/completions")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer fake-test-key")
        XCTAssertEqual(r.httpMethod,"POST")
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r.httpBody)) as? [String:Any])
        XCTAssertEqual(payload["model"] as? String, "lab/a"); XCTAssertEqual(payload["stream"] as? Bool, true)
        XCTAssertNil(payload["reasoning_effort"], "Auto must omit the field, not send null or a guessed default")
        XCTAssertNil(payload["api_key"]); XCTAssertEqual((payload["messages"] as? [[String:String]])?.first,["role":"user","content":"Hi"])
        XCTAssertNil(Wire.catalog(base: route, key: "").value(forHTTPHeaderField:"Authorization"))
    }
    func testExplicitReasoningEffortUsesExactModelIDInBothReplyModes() throws {
        let base = try Endpoint.base("https://unit.test/v1"), id = "Acme/gpt-6.2-sol"
        for effort in ReasoningEffort.allCases {
            for stream in [false, true] {
                let request = try Wire.chat(base: base, key: "", model: id, messages: [], stream: stream, effort: effort)
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                XCTAssertEqual(json["reasoning_effort"] as? String, effort.rawValue)
                XCTAssertEqual(json["model"] as? String, id)
                XCTAssertEqual(json["stream"] as? Bool, stream)
            }
        }
    }
}
