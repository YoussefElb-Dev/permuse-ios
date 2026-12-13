import Foundation
import XCTest
@testable import PermuseCore

/// Feeds the actual URLSession transport without making network connections.
private final class AssistantPluginHTTPFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        var status = 200, headers = ["Content-Type": "application/json", "Mcp-Session-Id": "abc"], body = Data()
        let good = #"{"jsonrpc":"2.0","id":"test","result":{"value":17}}"#
        switch url.path {
        case "/json": body = Data(good.utf8)
        case "/sse":
            headers["Content-Type"] = "text/event-stream; charset=utf-8"
            let event = "\u{FEFF}: keepalive\r\n\r\ndata: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\"}\r\n\r\n" +
                "id: 7\nevent: message\ndata: {\"jsonrpc\":\"2.0\",\ndata: \"id\":\"test\",\"result\":{\"value\":17}}\n\n"
            body = Data(event.utf8)
        case "/end-early": headers["Content-Type"] = "text/event-stream"; body = Data("data: {\"partial\":true}\n".utf8)
        case "/wrong-id": body = Data(good.replacingOccurrences(of: "test", with: "another").utf8)
        case "/oversize": body = Data(repeating: 32, count: AssistantPluginWire.responseLimit + 1)
        case "/html": headers["Content-Type"] = "text/html"; body = Data("unexpected".utf8)
        case "/redirect": status = 307; headers["Location"] = "https://different.example/final"
        case "/notification": status = 202
        default: status = 404
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class AssistantPluginHTTPTests: XCTestCase {
    private let http = AssistantPluginHTTP(configuration: {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AssistantPluginHTTPFixture.self]
        return config
    })

    private func request(_ path: String) throws -> URLRequest {
        var request = URLRequest(url: try AssistantPluginEndpoint("https://fixture.invalid/" + path).url)
        request.httpMethod = "POST"
        return request
    }

    func testJSONAndSSEYieldTheSameMatchingResponseAndSession() async throws {
        for path in ["json", "sse"] {
            let reply = try await http.send(request(path), id: "test")
            XCTAssertEqual(reply.session, "abc")
            XCTAssertEqual(try AssistantPluginWire.object(reply.result)["value"] as? Int, 17)
        }
        let ack = try await http.send(request("notification"), id: nil)
        XCTAssertTrue(ack.result.isEmpty)
    }

    func testRejectsWrongIDsIncompleteStreamsBadMIMEOverlongBodiesAndRedirects() async throws {
        for (path, reason) in [("wrong-id", "wrong ID"), ("end-early", "matching result"), ("html", "application/json"), ("oversize", "512 KiB"), ("redirect", "Redirect blocked")] {
            do { _ = try await http.send(request(path), id: "test"); XCTFail("Accepted " + path) }
            catch { XCTAssertTrue(error.localizedDescription.contains(reason), "\(path): \(error)") }
        }
    }
}
