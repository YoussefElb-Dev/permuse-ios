import Foundation
import UIKit
import XCTest
@testable import Permuse

/// Only used by this ephemeral URLSession. Echo the synthetic JPEG from the
/// actual HTTP body so the test can compare it without logging its bytes.
private final class PhotoBodyProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func body() throws -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { throw URLError(.badServerResponse) }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = stream.read(&buffer, maxLength: 4096)
            if n == 0 { return data }
            guard n > 0, data.count + n < 128_000 else { throw URLError(.badServerResponse) }
            data.append(contentsOf: buffer.prefix(n))
        }
    }

    override func startLoading() {
        do {
            let prefix = "data:image/jpeg;base64,"
            guard let url = request.url, url.host == "fixture.invalid", url.path == "/v1/chat/completions",
                  request.httpMethod == "POST",
                  let payload = try JSONSerialization.jsonObject(with: body()) as? [String: Any],
                  payload["model"] as? String == "pinned-vision",
                  let messages = payload["messages"] as? [[String: Any]], messages.count == 1,
                  messages[0]["role"] as? String == "user",
                  let parts = messages[0]["content"] as? [[String: Any]], parts.count == 2,
                  parts[0]["text"] as? String == "Read this",
                  parts[1]["type"] as? String == "image_url",
                  let image = parts[1]["image_url"] as? [String: String],
                  let value = image["url"], value.hasPrefix(prefix),
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                 headerFields: ["Content-Type": "application/json"]) else {
                throw URLError(.badServerResponse)
            }
            let encoded = String(value.dropFirst(prefix.count))
            let reply = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": encoded]]]])
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}

@MainActor final class ChatPhotoTransportTests: XCTestCase {
    func testStudioSendReachesHTTPWithPreparedJPEGAndPinnedModel() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.invalid/v1")
        provider.useManual("pinned-vision")
        provider.useManual("other-default")
        provider.stream = false
        let chat = ChatThread(route: ChatRoute(providerID: provider.id, providerName: provider.name, model: "pinned-vision"))
        try disk.save(Library(providers: [provider], chosen: provider.id, threads: [chat], lastThread: chat.id))
        let client = PortalClient(configuration: {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [PhotoBodyProtocol.self]
            return configuration
        })
        let studio = Studio(disk: disk, vault: MemoryVault(), client: client)
        let png = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        }.pngData()
        let jpeg = try ImagePrompt.prepare(XCTUnwrap(png))
        let target = try ChatPhotoImportTarget(studio: studio)
        studio.composerText = "Read this"
        try target.append([jpeg], to: studio)
        studio.send()
        let deadline = Date().addingTimeInterval(5)
        while studio.working != nil && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let reply = try XCTUnwrap(studio.thread?.messages.last)
        XCTAssertEqual(reply.role, .assistant)
        XCTAssertEqual(reply.state, .complete)
        XCTAssertTrue(Data(base64Encoded: reply.text) == jpeg)
    }
}
