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

    func testImageMimeAliasesAndParametersEncodeAsImageParts() throws {
        let cases = [("image/jpg", "image/jpeg"), ("image/pjpeg", "image/jpeg"),
                     ("image/x-png", "image/png"), ("image/jpeg; charset=utf-8", "image/jpeg")]
        for (raw, expected) in cases {
            let bytes = Data([1, 2, 3])
            let upload = UploadContent(name: "sample", mime: raw, data: bytes)
            let request = try Wire.chat(base: Endpoint.base("https://fixture.invalid/v1"), key: "", model: "test",
                                        messages: [Turn(role: .user, content: "Inspect", file: upload)], stream: false)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            let parts = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
            XCTAssertEqual(parts.compactMap { $0["type"] as? String }, ["text", "image_url"])
            XCTAssertEqual((parts.last?["image_url"] as? [String: String])?["url"], "data:\(expected);base64," + bytes.base64EncodedString())
            XCTAssertNil(parts.last?["file"])
        }
    }

    func testReviewCountsMatchTheImagePartsSentIncludingOriginalFiles() {
        let original = UploadContent(name: "proof.png", mime: "image/png", data: Data([1, 2, 3]))
        let combined = Turn(role: .user, content: "Compare", images: [Data([4, 5])], file: original)
        XCTAssertEqual(combined.imageCount, 2)
        XCTAssertEqual(combined.imageBytes, 5)
        XCTAssertEqual(combined.imageUpload, original)
        let other = Turn(role: .user, content: "", file: UploadContent(name: "report.pdf", mime: "application/pdf", data: Data([6])))
        XCTAssertNil(other.imageUpload)
        XCTAssertEqual(other.imageCount, 0)
        XCTAssertEqual(other.imageBytes, 0)
    }

    func testSniffImageMimeOverridesMismatchedOrGenericMime() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00])
        let jpg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00])
        let gif = Data([0x47, 0x49, 0x46, 0x38, 0x39, 0x61])
        let webp = Data([0x52, 0x49, 0x46, 0x46, 0x00, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50])
        for (bytes, declared, expected) in [(png, "application/octet-stream", "image/png"), (jpg, "image/png", "image/jpeg"), (gif, "application/octet-stream", "image/gif"), (webp, "application/octet-stream", "image/webp")] {
            let upload = UploadContent(name: "blob", mime: declared, data: bytes)
            let req = try Wire.chat(base: Endpoint.base("https://fixture.invalid/v1"), key: "", model: "test", messages: [Turn(role: .user, content: "Inspect", file: upload)], stream: false)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(req.httpBody)) as? [String: Any])
            let parts = try XCTUnwrap((body["messages"] as? [[String: Any]])?.last?["content"] as? [[String: Any]])
            XCTAssertEqual(parts.compactMap { $0["type"] as? String }, ["text", "image_url"])
            XCTAssertEqual((parts.last?["image_url"] as? [String: String])?["url"], "data:\(expected);base64," + bytes.base64EncodedString())
        }
        let imgReq = try Wire.chat(base: Endpoint.base("https://fixture.invalid/v1"), key: "", model: "test", messages: [Turn(role: .user, content: "PNG", images: [png])], stream: false)
        let imgBody = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(imgReq.httpBody)) as? [String: Any])
        let imgParts = try XCTUnwrap((imgBody["messages"] as? [[String: Any]])?.last?["content"] as? [[String: Any]])
        XCTAssertEqual((imgParts.last?["image_url"] as? [String: String])?["url"], "data:image/png;base64," + png.base64EncodedString())
    }

    func testLooksLikeRasterImageClassifiesCommonAndNonWebFormats() {
        XCTAssertTrue(UploadContent.looksLikeRasterImage(mime: "image/heic", filename: "photo.bin"))
        XCTAssertTrue(UploadContent.looksLikeRasterImage(mime: "application/octet-stream", filename: "IMG_0001.HEIC"))
        XCTAssertTrue(UploadContent.looksLikeRasterImage(mime: "application/octet-stream", filename: "shot.heif"))
        XCTAssertTrue(UploadContent.looksLikeRasterImage(mime: "image/tiff", filename: "scan.dat"))
        XCTAssertTrue(UploadContent.looksLikeRasterImage(mime: "application/octet-stream", filename: "pic.avif"))
        XCTAssertTrue(UploadContent.looksLikeRasterImage(mime: "application/octet-stream", filename: "pic.bmp"))
        XCTAssertFalse(UploadContent.looksLikeRasterImage(mime: "application/pdf", filename: "report.pdf"))
        XCTAssertFalse(UploadContent.looksLikeRasterImage(mime: "text/plain", filename: "notes.txt"))
        XCTAssertFalse(UploadContent.looksLikeRasterImage(mime: "image/svg+xml", filename: "vector.svg"))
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
