import Foundation
import XCTest
@testable import PermuseCore

final class UploadTests: XCTestCase {
    private func messages(_ turns: [Turn], stream: Bool = false) throws -> [[String: Any]] {
        let request = try Wire.chat(base: Endpoint.base("https://fixture.example/v1"), key: "", model: "lab/model",
                                    messages: turns, stream: stream)
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        return try XCTUnwrap(json["messages"] as? [[String: Any]])
    }

    func testFileUploadPreservesPromptFilenameMIMEAndBinaryBytesInBothReplyModes() throws {
        let upload = UploadContent(name: "Résumé 2.pdf", mime: "application/pdf", data: Data([0x00, 0xfb, 0xff, 0x10]))
        let turns = [Turn(role: .system, content: "Be brief"), Turn(role: .user, content: "Read this", file: upload)]
        for stream in [false, true] {
            let sent = try messages(turns, stream: stream)
            XCTAssertEqual(sent.compactMap { $0["role"] as? String }, ["system", "user"])
            XCTAssertEqual(sent.first?["content"] as? String, "Be brief")
            let parts = try XCTUnwrap(sent.last?["content"] as? [[String: Any]])
            XCTAssertEqual(parts.compactMap { $0["type"] as? String }, ["text", "file"])
            XCTAssertEqual(parts.first?["text"] as? String, "Read this")
            XCTAssertEqual(parts.last?["file"] as? [String: String],
                           ["filename": "Résumé 2.pdf", "file_data": "data:application/pdf;base64,APv/EA=="])
        }
    }

    func testOneTurnCanCarryAnImageAndAFileWithDistinctBytesAndMediaTypes() throws {
        let csv = UploadContent(name: "list.csv", mime: "text/csv", data: Data("a,b\n".utf8))
        let sent = try messages([Turn(role: .user, content: "Compare", image: Data([1, 2, 3]), file: csv)])
        let parts = try XCTUnwrap(sent.first?["content"] as? [[String: Any]])
        XCTAssertEqual(parts.compactMap { $0["type"] as? String }, ["text", "image_url", "file"])
        XCTAssertEqual(parts.compactMap { $0["image_url"] as? [String: String] }, [["url": "data:image/jpeg;base64,AQID"]])
        XCTAssertEqual(parts.last?["file"] as? [String: String],
                       ["filename": "list.csv", "file_data": "data:text/csv;base64,YSxiCg=="])
    }
}
