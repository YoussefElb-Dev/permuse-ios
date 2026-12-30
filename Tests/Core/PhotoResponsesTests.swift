import Foundation
import XCTest
@testable import PermuseCore

private final class PhotoEndpointFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url.host == "fixture.invalid", request.httpMethod == "POST" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let body: String
        let status: Int
        switch url.path {
        case "/v1/responses":
            status = 200
            body = #"{"status":"completed","model":"responses","output":[{"type":"message","role":"assistant","content":[{"type":"output_text","text":"OK"}]}]}"#
        case "/v1/chat/completions", "/unsupported/chat/completions":
            status = 200
            body = #"{"model":"chat","choices":[{"message":{"content":"OK"}}]}"#
        default:
            status = 404
            body = #"{"error":{"code":"route_missing"}}"#
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type":"application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class PhotoResponsesTests: XCTestCase {
    func testPhotosAndDocumentKeepOrderWithHistoryAndNoRemoteState() throws {
        let jpeg = Data([255, 216, 255, 224]), png = Data([137, 80, 78, 71, 13, 10, 26, 10])
        let turns = [Turn(role: .system, content: "Be brief"),
                     Turn(role: .user, content: "", images: [jpeg], file: UploadContent(name: "photo.bin", mime: "application/octet-stream", data: png)),
                     Turn(role: .assistant, content: "Two pictures"),
                     Turn(role: .user, content: "Compare them", file: UploadContent(name: "note.pdf", mime: "application/pdf", data: Data([1])))]
        let request = try PhotoResponses.request(base: Endpoint.base("https://fixture.invalid/path/v1"), key: "test-key",
                                                model: "pinned", turns: turns, effort: .low)
        XCTAssertEqual(request.url?.absoluteString, "https://fixture.invalid/path/v1/responses")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        let data = try XCTUnwrap(request.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "pinned")
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual(body["stream"] as? Bool, false)
        XCTAssertEqual(body["reasoning"] as? [String: String], ["effort": "low"])
        XCTAssertNil(body["previous_response_id"])
        XCTAssertNil(body["messages"])
        let input = try XCTUnwrap(body["input"] as? [[String: Any]])
        XCTAssertEqual(input.compactMap { $0["role"] as? String }, ["system", "user", "assistant", "user"])
        let parts = try input.map { try XCTUnwrap($0["content"] as? [[String: String]]) }
        XCTAssertEqual(parts[0], [["type": "input_text", "text": "Be brief"]])
        XCTAssertEqual(parts[1], [["type": "input_image", "image_url": "data:image/jpeg;base64," + jpeg.base64EncodedString()],
                                  ["type": "input_image", "image_url": "data:image/png;base64," + png.base64EncodedString()]])
        XCTAssertEqual(parts[2], [["type": "output_text", "text": "Two pictures"]])
        XCTAssertEqual(parts[3], [["type": "input_text", "text": "Compare them"],
                                  ["type": "input_file", "filename": "note.pdf", "file_data": "data:application/pdf;base64,AQ=="]])
    }

    func testOnlyOptedInImageRequestsUseResponsesAndNoRetryOnFailure() async throws {
        let client: PortalServing = PortalClient(configuration: {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [PhotoEndpointFixture.self]
            return config
        })
        var provider = Provider(name: "Fixture", base: "https://fixture.invalid/v1")
        let photo = Turn(role: .user, content: "", image: Data([1]))
        let followUp = Turn(role: .user, content: "What color?")
        func send(_ turns: [Turn], base: String = "https://fixture.invalid/v1") async throws -> String? {
            try await client.chatReply(provider: provider, base: Endpoint.base(base), key: "", model: "pinned",
                                       context: turns, effort: nil) { _ in }.model
        }
        let legacy = try await send([photo])
        XCTAssertEqual(legacy, "chat")
        provider.responsesForPhotos = true
        let withHistory = try await send([photo, Turn(role: .assistant, content: "A circle"), followUp])
        XCTAssertEqual(withHistory, "responses")
        let textOnly = try await send([followUp])
        XCTAssertEqual(textOnly, "chat")
        do {
            _ = try await send([photo], base: "https://fixture.invalid/unsupported")
            XCTFail("A failed image request must not be replayed via Chat Completions")
        } catch { XCTAssertEqual(error as? PortalError, .status(404)) }
    }

    func testResponseUsageRefusalAndIncompleteStates() throws {
        let result = try PhotoResponses.parse(Data(#"{"status":"completed","output":[{"type":"reasoning"},{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Blue"},{"type":"output_text","text":"circle"}]}],"usage":{"input_tokens":24,"output_tokens":2,"total_tokens":26}}"#.utf8))
        XCTAssertEqual(result.0, "Blue\ncircle")
        XCTAssertEqual(result.1.usage, TokenUsage(prompt_tokens: 24, completion_tokens: 2, total_tokens: 26))
        let refusal = try PhotoResponses.parse(Data(#"{"status":"completed","output":[{"type":"message","role":"assistant","content":[{"type":"refusal","refusal":"Declined"}]}]}"#.utf8))
        XCTAssertEqual(refusal.0, "Declined")
        let partial = try PhotoResponses.parse(Data(#"{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[{"role":"assistant","type":"message","content":[{"type":"output_text","text":"Partial"}]}]}"#.utf8))
        XCTAssertEqual(partial.0, "Partial")
        XCTAssertEqual(partial.1.interruption, .length)
        XCTAssertThrowsError(try PhotoResponses.parse(Data(#"{"status":"completed","output":[]}"#.utf8)))
        XCTAssertThrowsError(try PhotoResponses.parse(Data(#"{"status":"failed","error":{"message":"ignored"}}"#.utf8)))
        XCTAssertThrowsError(try PhotoResponses.parse(Data(#"{"status":"in_progress"}"#.utf8)))
    }
}
