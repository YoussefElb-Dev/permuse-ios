import Foundation
import XCTest
@testable import PermuseCore

final class MultiPhotoWireTests: XCTestCase {
    func testOrderedPhotosAreEncodedAsOrderedImageParts() throws {
        let request = try Wire.chat(
            base: Endpoint.base("https://unit.test/v1"), key: "", model: "vision",
            messages: [Turn(role: .user, content: "Compare", images: [Data([1]), Data([2])])], stream: false
        )
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let parts = try XCTUnwrap(messages.first?["content"] as? [[String: Any]])
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[0]["type"] as? String, "text")
        XCTAssertEqual((parts[1]["image_url"] as? [String: String])?["url"], "data:image/jpeg;base64,AQ==")
        XCTAssertEqual((parts[2]["image_url"] as? [String: String])?["url"], "data:image/jpeg;base64,Ag==")
    }

    func testPhotoOnlyTurnOmitsEmptyTextPart() throws {
        let request = try Wire.chat(
            base: Endpoint.base("https://unit.test/v1"), key: "", model: "vision",
            messages: [Turn(role: .user, content: "", images: [Data([3])])], stream: false
        )
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let parts = try XCTUnwrap(messages.first?["content"] as? [[String: Any]])
        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(parts[0]["type"] as? String, "image_url")
    }

    func testOriginalImageUploadIsAnImagePartAndOtherFilesRemainFiles() throws {
        let png = Data([137, 80, 78, 71, 13, 10, 26, 10, 0])
        let photo = UploadContent(name: "private.png", mime: "image/png", data: png)
        let request = try Wire.chat(base: Endpoint.base("https://fixture.invalid/v1"), key: "", model: "test",
                                    messages: [Turn(role: .user, content: "Compare", images: [Data([1])], file: photo)], stream: false)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let parts = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
        XCTAssertEqual(parts.compactMap { $0["type"] as? String }, ["text", "image_url", "image_url"])
        XCTAssertEqual((parts.last?["image_url"] as? [String: String])?["url"], "data:image/png;base64," + png.base64EncodedString())
        XCTAssertNil(parts.last?["file"])
    }

    func testLegacyImageIDMigratesToTheFirstPhotoID() throws {
        let id = UUID()
        let json = """
        {"id":"\(UUID().uuidString)","role":"user","text":"old","imageID":"\(id.uuidString)"}
        """
        let entry = try JSONDecoder().decode(Entry.self, from: Data(json.utf8))
        XCTAssertEqual(entry.photoIDs, [id])
        XCTAssertEqual(entry.imageID, id)
    }
}
