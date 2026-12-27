import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Permuse

/// Record synthetic examples of the same bodies sent by PortalClient. They
/// contain no account data or headers. This test never leaves the simulator.
private actor VisionRequestRecorder: PortalServing {
    private(set) var bodies: [Data] = []

    func discover(base: URL, key: String) async throws -> [String] { ["gpt-4.1-mini"] }

    func reply(base: URL, key: String, model: String, context: [Turn], stream: Bool,
               effort: ReasoningEffort?, requestUsage: Bool,
               receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        guard base.host == "fixture.invalid", key.isEmpty else { throw URLError(.badURL) }
        let request = try Wire.chat(base: base, key: key, model: model, messages: context,
                                    stream: stream, effort: effort, requestUsage: requestUsage)
        guard let body = request.httpBody else { throw URLError(.badServerResponse) }
        bodies.append(body)
        await receive(bodies.count == 1 ? "4827" : "blue circle")
        return ReplyInfo(model: model)
    }
}

@MainActor final class VisionRequestTests: XCTestCase {
    func testPhotosAndFollowUpProduceReplayableVisionBodies() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var provider = Provider(name: "Synthetic fixture", base: "https://fixture.invalid/v1")
        provider.useManual("gpt-4.1-mini")
        provider.stream = true
        try disk.save(Library(providers: [provider], chosen: provider.id))
        let recorder = VisionRequestRecorder()
        let studio = Studio(disk: disk, vault: MemoryVault(), client: recorder)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let page = CGRect(x: 0, y: 0, width: 720, height: 260)
        let image = UIGraphicsImageRenderer(bounds: page, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(page)
            ("4827" as NSString).draw(at: CGPoint(x: 28, y: 34), withAttributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 158, weight: .bold),
                .foregroundColor: UIColor.black
            ])
            UIColor.blue.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 500, y: 42, width: 176, height: 176))
        }
        let url = disk.folder.appendingPathComponent("fixture.png")
        try image.write(to: url)
        let target = try ChatPhotoImportTarget(studio: studio)
        let imported = try await ChatPhotoImport.files([url])
        try target.append(imported, to: studio)
        studio.composerText = "Read the four digits in the picture. Reply with only the digits."
        studio.send()
        try await waitForReply(studio)
        studio.composerText = "What color and shape is to the right of the digits in that image? Reply with just the color and shape."
        studio.send()
        try await waitForReply(studio)

        let bodies = await recorder.bodies
        XCTAssertEqual(bodies.count, 2)
        for (index, data) in bodies.enumerated() {
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let turns = try XCTUnwrap(json["messages"] as? [[String: Any]])
            XCTAssertEqual(turns.count, index == 0 ? 1 : 3)
            XCTAssertEqual(turns.first?["role"] as? String, "user")
            let parts = try XCTUnwrap(turns.first?["content"] as? [[String: Any]])
            XCTAssertEqual(parts.compactMap { $0["type"] as? String }, ["text", "image_url"])
            let picture = try XCTUnwrap(parts.last?["image_url"] as? [String: String])
            XCTAssertEqual(picture["url"], "data:image/jpeg;base64," + imported[0].base64EncodedString())
            XCTAssertEqual(json["model"] as? String, "gpt-4.1-mini")
            XCTAssertEqual(json["stream"] as? Bool, true)
            let sample = XCTAttachment(data: data, uniformTypeIdentifier: UTType.json.identifier)
            sample.name = "Synthetic vision request \(index + 1)"
            sample.lifetime = .keepAlways
            add(sample)
        }
    }

    private func waitForReply(_ studio: Studio) async throws {
        let deadline = Date().addingTimeInterval(5)
        while studio.working != nil && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(studio.working)
        XCTAssertEqual(studio.thread?.messages.last?.state, .complete)
    }
}
