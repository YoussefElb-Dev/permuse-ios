import Foundation
import XCTest
@testable import PermuseCore

private struct StubHTTPFixture: Sendable {
    var statusCode = 200
    var headers = ["Content-Type": "application/json"]
    var chunks = [Data]()
    var failsBeforeResponse = false
    var failsAfterChunks = false
    var keepsConnectionOpen = false
}

private struct RecordedRequest: Sendable {
    let url: String?
    let method: String?
    let authorization: String?
    let contentType: String?
}

private final class TestStubServer: @unchecked Sendable {
    let host = "portal-\(UUID().uuidString.lowercased()).example.invalid"
    private let fixture: StubHTTPFixture
    private let lock = NSLock()
    private var requests = [RecordedRequest]()

    init(_ fixture: StubHTTPFixture) {
        self.fixture = fixture
        TestStubRegistry.shared.register(self, host: host)
    }

    func unregister() {
        TestStubRegistry.shared.unregister(host: host)
    }

    func baseURL() throws -> URL {
        try Endpoint.base("https://\(host)/v1")
    }

    func record(_ request: URLRequest) -> StubHTTPFixture {
        lock.lock()
        requests.append(RecordedRequest(url: request.url?.absoluteString,
                                        method: request.httpMethod,
                                        authorization: request.value(forHTTPHeaderField: "Authorization"),
                                        contentType: request.value(forHTTPHeaderField: "Content-Type")))
        lock.unlock()
        return fixture
    }

    func recordedRequests() -> [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }
}

private final class TestStubRegistry: @unchecked Sendable {
    static let shared = TestStubRegistry()
    private let lock = NSLock()
    private var servers = [String: TestStubServer]()

    func register(_ server: TestStubServer, host: String) {
        lock.lock()
        servers[host.lowercased()] = server
        lock.unlock()
    }

    func unregister(host: String) {
        lock.lock()
        servers.removeValue(forKey: host.lowercased())
        lock.unlock()
    }

    func server(for host: String) -> TestStubServer? {
        lock.lock()
        defer { lock.unlock() }
        return servers[host.lowercased()]
    }
}

private final class PortalTestURLProtocol: URLProtocol {
    private let stateLock = NSLock()
    private let deliveryQueue = DispatchQueue(label: "Permuse.PortalTestURLProtocol.delivery")
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.hasSuffix(".example.invalid") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let host = url.host,
              let server = TestStubRegistry.shared.server(for: host) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let fixture = server.record(request)
        if fixture.failsBeforeResponse {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        guard let response = HTTPURLResponse(url: url, statusCode: fixture.statusCode,
                                             httpVersion: "HTTP/1.1", headerFields: fixture.headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        deliver(fixture, chunkIndex: 0)
    }

    private func deliver(_ fixture: StubHTTPFixture, chunkIndex: Int) {
        let isTerminal = chunkIndex == fixture.chunks.count
        deliveryQueue.asyncAfter(deadline: .now() + .milliseconds(isTerminal ? 15 : 1)) { [weak self] in
            guard let self, !self.isStopped else { return }
            guard !isTerminal else {
                if fixture.failsAfterChunks {
                    self.client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                } else if !fixture.keepsConnectionOpen {
                    self.client?.urlProtocolDidFinishLoading(self)
                }
                return
            }
            self.client?.urlProtocol(self, didLoad: fixture.chunks[chunkIndex])
            self.deliver(fixture, chunkIndex: chunkIndex + 1)
        }
    }

    override func stopLoading() {
        stateLock.lock()
        stopped = true
        stateLock.unlock()
    }

    private var isStopped: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopped
    }
}

private actor ReceivedText {
    private var fragments = [String]()

    func append(_ fragment: String) {
        fragments.append(fragment)
    }

    func all() -> String { fragments.joined() }
}

final class PortalClientTests: XCTestCase {
    private func client() -> PortalClient {
        PortalClient(configuration: {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [PortalTestURLProtocol.self]
            return config
        })
    }

    private func jsonFixture(_ text: String, status: Int = 200) -> StubHTTPFixture {
        StubHTTPFixture(statusCode: status, headers: ["Content-Type": "application/json; charset=utf-8"],
                        chunks: [Data(text.utf8)])
    }

    func testDiscoverUsesOnlyTheEphemeralURLProtocolFixture() async throws {
        let server = TestStubServer(jsonFixture(#"{"data":[{"id":"beta"},{"id":"alpha"}]}"#))
        defer { server.unregister() }

        let models = try await client().discover(base: server.baseURL(), key: "fake-test-key")

        XCTAssertEqual(models, ["alpha", "beta"])
        let request = try XCTUnwrap(server.recordedRequests().first)
        XCTAssertEqual(request.url, "https://\(server.host)/v1/models")
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.authorization, "Bearer fake-test-key")
    }

    func testJSONReplyDeliversCompletionTextAndUsesChatRoute() async throws {
        let body = #"{"choices":[{"message":{"content":"A JSON answer"},"finish_reason":"stop"}]}"#
        let server = TestStubServer(jsonFixture(body))
        defer { server.unregister() }
        let received = ReceivedText()

        try await client().reply(base: server.baseURL(), key: "", model: "text/model",
                                 context: [.init(role: .user, content: "Hi")], stream: true) {
            await received.append($0)
        }

        let output = await received.all()
        XCTAssertEqual(output, "A JSON answer")
        let request = try XCTUnwrap(server.recordedRequests().first)
        XCTAssertEqual(request.url, "https://\(server.host)/v1/chat/completions")
        XCTAssertEqual(request.method, "POST")
        XCTAssertNil(request.authorization)
        XCTAssertEqual(request.contentType, "application/json")
    }

    func testSSEReplyHandlesMixedLineEndingsAndIrregularByteChunks() async throws {
        let body = ": heartbeat\r" +
            "data: {\"choices\":[{\"delta\":{\"content\":\"Hello \"}}]}\n\n" +
            "data: {\"choices\":[{\"delta\":{\"content\":\"🌌\"}}]}\r\n\r\n" +
            "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n"
        let bytes = Array(body.utf8)
        let server = TestStubServer(StubHTTPFixture(
            headers: ["Content-Type": "text/event-stream; charset=utf-8"],
            chunks: bytes.map { Data([$0]) }))
        defer { server.unregister() }
        let received = ReceivedText()

        try await client().reply(base: server.baseURL(), key: "", model: "stream/model",
                                 context: [.init(role: .user, content: "Say hello")], stream: true) {
            await received.append($0)
        }

        let output = await received.all()
        XCTAssertEqual(output, "Hello 🌌")
    }

    func testSSETruncationDeliversTextFromTheFinishFrameBeforeThrowing() async throws {
        let body = "data: {\"choices\":[{\"delta\":{\"content\":\"partial\"}}]}\n\n" +
            "data: {\"choices\":[{\"delta\":{\"content\":\" tail\"},\"finish_reason\":\"length\"}]}\r\n\r\n"
        let server = TestStubServer(StubHTTPFixture(
            headers: ["Content-Type": "text/event-stream"], chunks: [Data(body.utf8)]))
        defer { server.unregister() }
        let received = ReceivedText()

        do {
            try await client().reply(base: server.baseURL(), key: "", model: "stream/model",
                                     context: [.init(role: .user, content: "Continue")], stream: true) {
                await received.append($0)
            }
            XCTFail("Expected an output-limit error")
        } catch {
            XCTAssertEqual(error as? PortalError, .truncated)
        }

        let output = await received.all()
        XCTAssertEqual(output, "partial tail")
    }

    func testJSONTruncationDeliversFinalTextBeforeThrowing() async throws {
        let body = #"{"choices":[{"message":{"content":"JSON partial"},"finish_reason":"length"}]}"#
        let server = TestStubServer(jsonFixture(body))
        defer { server.unregister() }
        let received = ReceivedText()

        do {
            try await client().reply(base: server.baseURL(), key: "", model: "text/model",
                                     context: [.init(role: .user, content: "Continue")], stream: false) {
                await received.append($0)
            }
            XCTFail("Expected an output-limit error")
        } catch {
            XCTAssertEqual(error as? PortalError, .truncated)
        }

        let output = await received.all()
        XCTAssertEqual(output, "JSON partial")
    }

    func testHTTPAndTransportErrorsAreSurfaced() async throws {
        let statusServer = TestStubServer(jsonFixture(#"{"error":{"message":"not included in the UI"}}"#, status: 429))
        defer { statusServer.unregister() }
        do {
            _ = try await client().discover(base: statusServer.baseURL(), key: "")
            XCTFail("Expected the rate-limit status to be reported")
        } catch {
            XCTAssertEqual(error as? PortalError, .status(429))
        }

        var offline = StubHTTPFixture()
        offline.failsBeforeResponse = true
        let networkServer = TestStubServer(offline)
        defer { networkServer.unregister() }
        do {
            _ = try await client().discover(base: networkServer.baseURL(), key: "")
            XCTFail("Expected a transport failure")
        } catch {
            XCTAssertTrue(error is URLError, "Unexpected transport error: \(error)")
        }
    }

    func testUnexpectedSSEEOFReportsUnfinishedAfterPreservingText() async throws {
        let body = "data: {\"choices\":[{\"delta\":{\"content\":\"partial before disconnect\"}}]}\n\n"
        let server = TestStubServer(StubHTTPFixture(
            headers: ["Content-Type": "text/event-stream"], chunks: [Data(body.utf8)]))
        defer { server.unregister() }
        let received = ReceivedText()

        do {
            try await client().reply(base: server.baseURL(), key: "", model: "stream/model",
                                     context: [.init(role: .user, content: "Hi")], stream: true) {
                await received.append($0)
            }
            XCTFail("Expected the interrupted connection to fail")
        } catch {
            XCTAssertEqual(error as? PortalError, .unfinished)
        }
        let output = await received.all()
        XCTAssertEqual(output, "partial before disconnect")
    }

    func testCancellationStopsAnOpenSSEResponse() async throws {
        let firstFrame = "data: {\"choices\":[{\"delta\":{\"content\":\"started\"}}]}\n\n"
        let server = TestStubServer(StubHTTPFixture(
            headers: ["Content-Type": "text/event-stream"], chunks: [Data(firstFrame.utf8)],
            keepsConnectionOpen: true))
        defer { server.unregister() }
        let received = expectation(description: "first stream piece delivered")
        let request = Task {
            try await client().reply(base: server.baseURL(), key: "", model: "stream/model",
                                     context: [.init(role: .user, content: "Hi")], stream: true) { _ in
                received.fulfill()
            }
        }

        await fulfillment(of: [received], timeout: 3)
        request.cancel()
        do {
            try await request.value
            XCTFail("Expected task cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError || (error as? URLError)?.code == .cancelled,
                          "Unexpected cancellation result: \(error)")
        }
    }

    func testJSONResponseBoundRejectsPayloadOverFourMiB() async throws {
        let server = TestStubServer(StubHTTPFixture(
            headers: ["Content-Type": "application/json"],
            chunks: [Data(repeating: 0x20, count: 4 * 1024 * 1024 + 1)]))
        defer { server.unregister() }

        do {
            _ = try await client().discover(base: server.baseURL(), key: "")
            XCTFail("Expected the response size limit to be enforced")
        } catch {
            XCTAssertEqual(error as? PortalError, .tooLarge)
        }
    }

    func testResponseBoundRejectsOversizedSSE() async throws {
        let server = TestStubServer(StubHTTPFixture(
            headers: ["Content-Type": "text/event-stream"],
            chunks: [Data(repeating: 0x78, count: 12 * 1024 * 1024 + 1)]))
        defer { server.unregister() }
        do {
            try await client().reply(base: server.baseURL(), key: "", model: "stream/model",
                                     context: [.init(role: .user, content: "Hi")], stream: true) { _ in }
            XCTFail("Expected the SSE response limit to be enforced")
        } catch {
            XCTAssertEqual(error as? PortalError, .tooLarge)
        }
    }
}
