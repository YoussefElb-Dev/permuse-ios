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
            if let url = request.url, url.host == "fixture.invalid", url.path == "/v1/responses" {
                try respondToPhoto(url)
                return
            }
            let prefix = "data:image/jpeg;base64,"
            guard let url = request.url, url.host == "fixture.invalid", url.path == "/v1/chat/completions",
                  request.httpMethod == "POST",
                  let payload = try JSONSerialization.jsonObject(with: body()) as? [String: Any],
                  payload["model"] as? String == "pinned-vision",
                  let stream = payload["stream"] as? Bool,
                  let messages = payload["messages"] as? [[String: Any]], let first = messages.first,
                  first["role"] as? String == "user",
                  let parts = first["content"] as? [[String: Any]], let photo = parts.last,
                  photo["type"] as? String == "image_url",
                  let image = photo["image_url"] as? [String: String],
                  let value = image["url"], value.hasPrefix(prefix) else {
                throw URLError(.badServerResponse)
            }
            let encoded = String(value.dropFirst(prefix.count))
            let captioned = parts.count == 2 && parts[0]["type"] as? String == "text"
                && parts[0]["text"] as? String == "Read this"
            if stream {
                guard captioned || parts.count == 1 else { throw URLError(.badServerResponse) }
                try streamReply(url: url, messages: messages, captioned: captioned, encoded: encoded)
                return
            }
            guard messages.count == 1, captioned,
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                 headerFields: ["Content-Type": "application/json"]) else {
                throw URLError(.badServerResponse)
            }
            let reply = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": encoded]]]])
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }

    private func respondToPhoto(_ url: URL) throws {
        let prefix = "data:image/jpeg;base64,"
        guard request.httpMethod == "POST", request.value(forHTTPHeaderField: "Accept") == "application/json",
              let payload = try JSONSerialization.jsonObject(with: body()) as? [String: Any],
              payload["store"] as? Bool == false, payload["stream"] as? Bool == false,
              payload["model"] as? String == "pinned-vision",
              let messages = payload["input"] as? [[String: Any]], messages.count == 1,
              messages[0]["role"] as? String == "user",
              let parts = messages[0]["content"] as? [[String: String]], parts.count == 2,
              parts[0] == ["type": "input_text", "text": "Read this"], parts[1]["type"] == "input_image",
              let urlString = parts[1]["image_url"], urlString.hasPrefix(prefix),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                             headerFields: ["Content-Type": "application/json"]) else {
            throw URLError(.badServerResponse)
        }
        let part = ["type": "output_text", "text": "Responses " + String(urlString.dropFirst(prefix.count))]
        let message: [String: Any] = ["type": "message", "role": "assistant", "content": [part]]
        let data = try JSONSerialization.data(withJSONObject: ["status": "completed", "output": [message]])
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func streamReply(url: URL, messages: [[String: Any]], captioned: Bool, encoded: String) throws {
        guard request.value(forHTTPHeaderField: "Accept")?.contains("text/event-stream") == true,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                             headerFields: ["Content-Type": "text/event-stream"]) else {
            throw URLError(.badServerResponse)
        }
        let label: String
        switch messages.count {
        case 1:
            label = captioned ? "Captioned photo " : "Photo "
        case 3:
            // The first SSE reply must be replayed as plain text between the two user turns.
            guard !captioned, messages[1]["role"] as? String == "assistant",
                  messages[1]["content"] as? String == "Photo " + encoded,
                  messages[2]["role"] as? String == "user",
                  messages[2]["content"] as? String == "Describe the same photo." else {
                throw URLError(.badServerResponse)
            }
            label = "Follow-up "
        default:
            throw URLError(.badServerResponse)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for piece in [label, encoded] {
            var event = Data("data: ".utf8)
            event.append(try JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": piece]]]]))
            event.append(Data("\n\n".utf8))
            client?.urlProtocol(self, didLoad: event)
        }
        client?.urlProtocol(self, didLoad: Data("data: [DONE]\n\n".utf8))
        client?.urlProtocolDidFinishLoading(self)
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

    func testStreamingCaptionedPhotoReachesChatCompletionsWithPreparedJPEGAndPinnedModel() async throws {
        let (studio, jpeg) = try photoDraft()
        studio.composerText = "Read this"
        try await sendAndCheckPhoto(studio, label: "Captioned photo ", jpeg: jpeg)
    }

    func testResponsesOptionSendsTheSamePreparedJPEGToThePinnedModel() async throws {
        let (studio, jpeg) = try photoDraft(responsesForPhotos: true)
        studio.composerText = "Read this"
        try await sendAndCheckPhoto(studio, label: "Responses ", jpeg: jpeg)
    }

    func testStreamingTextFollowUpReplaysPhotoOnlyTurnAndAssistantInOrder() async throws {
        let (studio, jpeg) = try photoDraft()
        try await sendAndCheckPhoto(studio, label: "Photo ", jpeg: jpeg)
        XCTAssertTrue(studio.draftPhotos.isEmpty)
        studio.composerText = "Describe the same photo."
        try await sendAndCheckPhoto(studio, label: "Follow-up ", jpeg: jpeg)

        let messages = try XCTUnwrap(studio.thread?.messages)
        XCTAssertEqual(messages.map(\.role), [.user, .assistant, .user, .assistant])
        XCTAssertEqual(messages.map { $0.photoIDs.count }, [1, 0, 0, 0])
    }

    private func photoDraft(responsesForPhotos: Bool = false) throws -> (Studio, Data) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let disk = ShelfDisk(folder: folder)
        var provider = Provider(name: "Fixture", base: "https://fixture.invalid/v1")
        provider.useManual("pinned-vision")
        provider.useManual("other-default")
        provider.stream = true
        provider.responsesForPhotos = responsesForPhotos
        let chat = ChatThread(route: ChatRoute(providerID: provider.id, providerName: provider.name, model: "pinned-vision"))
        try disk.save(Library(providers: [provider], chosen: provider.id, threads: [chat], lastThread: chat.id))
        let client = PortalClient(configuration: {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [PhotoBodyProtocol.self]
            return configuration
        })
        let studio = Studio(disk: disk, vault: MemoryVault(), client: client)
        let png = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        }.pngData()
        let jpeg = try ImagePrompt.prepare(XCTUnwrap(png))
        XCTAssertTrue(jpeg.starts(with: [0xFF, 0xD8, 0xFF]))
        XCTAssertNotNil(UIImage(data: jpeg)?.cgImage)
        try ChatPhotoImportTarget(studio: studio).append([jpeg], to: studio)
        return (studio, jpeg)
    }

    private func sendAndCheckPhoto(_ studio: Studio, label: String, jpeg: Data,
                                    file: StaticString = #filePath, line: UInt = #line) async throws {
        XCTAssertEqual(studio.routeProvider?.selected, "other-default", file: file, line: line)
        studio.send()
        XCTAssertTrue(studio.busyHere, file: file, line: line)
        let deadline = Date().addingTimeInterval(5)
        while studio.working != nil && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        guard studio.working == nil else {
            studio.stop()
            return XCTFail("Timed out waiting for the photo reply", file: file, line: line)
        }
        let reply = try XCTUnwrap(studio.thread?.messages.last, file: file, line: line)
        XCTAssertEqual(reply.role, .assistant, file: file, line: line)
        XCTAssertEqual(reply.state, .complete, file: file, line: line)
        XCTAssertEqual(reply.model, "pinned-vision", file: file, line: line)
        XCTAssertTrue(reply.text.hasPrefix(label), "Unexpected photo reply", file: file, line: line)
        let received = Data(base64Encoded: String(reply.text.dropFirst(label.count)))
        XCTAssertTrue(received == jpeg, "HTTP image bytes differ from the prepared JPEG", file: file, line: line)
    }
}
