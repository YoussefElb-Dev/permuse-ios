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
    func testSSEAcceptsMixedCRLineEndings() throws {
        var parser = EventFrames()
        let event = ": ping\revent: message\ndata: {\"choices\":[\rdata: {\"delta\":{\"content\":\"Mixed endings\"}}]}\n\r"
        var payloads = [String]()
        for byte in event.utf8 { if let payload = try parser.push(byte) { payloads.append(payload) } }
        XCTAssertEqual(payloads, ["{\"choices\":[\n{\"delta\":{\"content\":\"Mixed endings\"}}]}"])
        XCTAssertEqual(try Wire.event(try XCTUnwrap(payloads.first)), .piece("Mixed endings", finished: false))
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
    func testLengthAndFilteredFinishReasonsKeepFinalTextVisible() throws {
        let truncated = #"{"choices":[{"delta":{"content":"tail"},"finish_reason":"length"}]}"#
        let filtered = #"{"choices":[{"delta":{"content":"partial"},"finish_reason":"content_filter"}]}"#
        XCTAssertEqual(try Wire.event(truncated), .interrupted("tail", .truncated))
        XCTAssertEqual(try Wire.event(filtered), .interrupted("partial", .filtered))
        XCTAssertEqual(try Wire.fullResult(Data(#"{"choices":[{"message":{"content":"partial"},"finish_reason":"length"}]}"#.utf8)).text, "partial")
        XCTAssertThrowsError(try Wire.full(Data(#"{"choices":[{"message":{"content":"partial"},"finish_reason":"length"}]}"#.utf8))) { error in
            XCTAssertEqual(error as? PortalError, .truncated)
        }
    }

    func testRejectsAssistantImagesInvalidImageAndTooManyImages() throws {
        let route = try Endpoint.base("https://unit.test/v1")
        let image = ImageAttachment(data: Data([0xff, 0xd8, 0xff, 0xd9]))
        for turn in [Turn(role: .assistant, content: "", images: [image]),
                     Turn(role: .user, content: "", images: Array(repeating: image, count: ImageAttachment.maxPerTurn + 1)),
                     Turn(role: .user, content: "", images: [ImageAttachment(data: image.data, mimeType: "image/png")])] {
            XCTAssertThrowsError(try Wire.chat(base: route, key: "", model: "vision", messages: [turn], stream: false)) { error in
                XCTAssertEqual(error as? PortalError, .invalidImage)
            }
        }
    }

    func testDataURIPaddingIsAccountedBeforeAllocatingRequestBody() throws {
        let route = try Endpoint.base("https://unit.test/v1")
        let attachment = ImageAttachment(data: Data(repeating: 1, count: ImageAttachment.maxBytes))
        let turns = Array(repeating: Turn(role: .user, content: "", images: [attachment]), count: 13)
        XCTAssertThrowsError(try Wire.chat(base: route, key: "", model: "vision", messages: turns, stream: false)) { error in
            XCTAssertEqual(error as? PortalError, .contextTooLarge)
        }
    }
    func testTextOnlyChatRequestKeepsContentAsAString() throws {
        let route = try Endpoint.base("https://unit.test/api/v1/")
        let r = try Wire.chat(base: route, key: "fake-test-key", model: "lab/a", messages: [.init(role: .user, content: "Hi")], stream: true)
        XCTAssertEqual(r.url?.absoluteString, "https://unit.test/api/v1/chat/completions")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer fake-test-key")
        XCTAssertEqual(r.httpMethod,"POST")
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r.httpBody)) as? [String:Any])
        XCTAssertEqual(payload["model"] as? String, "lab/a"); XCTAssertEqual(payload["stream"] as? Bool, true)
        XCTAssertNil(payload["api_key"])
        let messages = try XCTUnwrap(payload["messages"] as? [[String:Any]])
        XCTAssertEqual(messages.first?["role"] as? String, "user")
        XCTAssertEqual(messages.first?["content"] as? String, "Hi")
        XCTAssertNil(Wire.catalog(base: route, key: "").value(forHTTPHeaderField:"Authorization"))
    }

    func testVisionChatEncodesJPEGPiecesAndOmitsEmptyImageText() throws {
        let route = try Endpoint.base("https://unit.test/api/v1")
        let jpeg = ImageAttachment(id: UUID(uuidString: "D2C8D3B9-3B8E-4FB0-9FC3-FAAA10334C14")!,
                                   data: Data([0xff, 0xd8, 0xff, 0xd9]), mimeType: "image/jpeg")
        let mixed = try Wire.chat(base: route, key: "", model: "vision/model",
                                  messages: [.init(role: .user, content: "Describe this", images: [jpeg])], stream: false)
        let mixedPayload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(mixed.httpBody)) as? [String:Any])
        let mixedMessages = try XCTUnwrap(mixedPayload["messages"] as? [[String:Any]])
        let mixedParts = try XCTUnwrap(mixedMessages[0]["content"] as? [[String:Any]])
        XCTAssertEqual(mixedParts.count, 2)
        XCTAssertEqual(mixedParts[0]["type"] as? String, "text")
        XCTAssertEqual(mixedParts[0]["text"] as? String, "Describe this")
        XCTAssertEqual(mixedParts[1]["type"] as? String, "image_url")
        let imageURL = try XCTUnwrap(mixedParts[1]["image_url"] as? [String:String])
        XCTAssertEqual(imageURL["url"], "data:image/jpeg;base64,/9j/2Q==")

        let imageOnly = try Wire.chat(base: route, key: "", model: "vision/model",
                                      messages: [.init(role: .user, content: "", images: [jpeg])], stream: false)
        let imagePayload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(imageOnly.httpBody)) as? [String:Any])
        let imageMessages = try XCTUnwrap(imagePayload["messages"] as? [[String:Any]])
        let imageParts = try XCTUnwrap(imageMessages[0]["content"] as? [[String:Any]])
        XCTAssertEqual(imageParts.count, 1)
        XCTAssertEqual(imageParts[0]["type"] as? String, "image_url")
        XCTAssertNil(imageParts[0]["text"])
    }

    func testChatRequestRejectsContextAboveSixteenMiB() throws {
        let route = try Endpoint.base("https://unit.test/api/v1")
        let oversized = String(repeating: "x", count: 16 * 1024 * 1024)
        XCTAssertThrowsError(try Wire.chat(base: route, key: "", model: "text/model",
                                            messages: [.init(role: .user, content: oversized)], stream: false)) { error in
            XCTAssertEqual(error as? PortalError, .contextTooLarge)
        }
    }
}
