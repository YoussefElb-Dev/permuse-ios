import Foundation
import XCTest
@testable import PermuseCore

private final class ReplyFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        // /<json|sse>/<finish_reason>/<empty|partial>/chat/completions
        let path = url.pathComponents
        let sse = path[1] == "sse", reason = path[2], empty = path[3] == "empty"
        let body: String
        if sse {
            let first = empty ? "" : "data: " + #"{"model":"reported","choices":[{"delta":{"content":"par"}}]}"# + "\n\n"
            let finalDelta = empty ? "{}" : #"{"content":"tial"}"#
            body = first + "data: " + #"{"choices":[{"delta":\#(finalDelta),"finish_reason":"\#(reason)"}]}"# + "\n\n"
                + "data: " + #"{"choices":[],"usage":{"total_tokens":7}}"# + "\n\ndata: [DONE]\n\n"
        } else {
            let content = empty ? "null" : #""partial""#
            body = #"{"model":"reported","usage":{"total_tokens":7},"choices":[{"message":{"content":\#(content)},"finish_reason":"\#(reason)"}]}"#
        }
        let headers = ["Content-Type": sse ? "text/event-stream" : "application/json"]
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private actor ReceivedReply {
    var text = ""
    func append(_ part: String) { text += part }
}

final class PortalReplyTests: XCTestCase {
    private func reply(_ transport: String, reason: String, empty: Bool = false, requestUsage: Bool = true) async throws -> (String, ReplyInfo) {
        let client = PortalClient(configuration: {
            let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [ReplyFixture.self]; return config
        })
        let url = try XCTUnwrap(URL(string: "https://fixture.invalid/\(transport)/\(reason)/\(empty ? "empty" : "partial")"))
        let received = ReceivedReply()
        let info = try await client.reply(base: url, key: "", model: "pinned", context: [], stream: transport == "sse", effort: nil, requestUsage: requestUsage) {
            await received.append($0)
        }
        return (await received.text, info)
    }

    func testPartialOutputAndUsageSurviveTerminalChunkAndUsageTrailer() async throws {
        for transport in ["json", "sse"] {
            for reason in ["length", "content_filter", "stop", "unknown"] {
                let (text, info) = try await reply(transport, reason: reason)
                XCTAssertEqual(text, "partial")
                XCTAssertEqual(info.interruption, ReplyInterruption(rawValue: reason))
                XCTAssertEqual(info.model, "reported"); XCTAssertEqual(info.usage?.total, 7)
            }
        }
    }

    func testFilteredWithoutTextIsDistinctFromAnEmptySuccessfulReply() async throws {
        for transport in ["json", "sse"] {
            let (text, info) = try await reply(transport, reason: "content_filter", empty: true, requestUsage: false)
            XCTAssertEqual(text, ""); XCTAssertEqual(info.interruption, .contentFilter)
            do { _ = try await reply(transport, reason: "stop", empty: true); XCTFail("Expected empty reply") }
            catch { XCTAssertEqual(error as? PortalError, .emptyReply) }
        }
    }
}
