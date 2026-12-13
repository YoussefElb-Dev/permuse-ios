import Foundation
import XCTest
@testable import PermuseCore

final class ImageStudioWireTests: XCTestCase {
    let base = "https://images.example/proxy/v1/"
    let recipe = ImageStudioRecipe(model: "image/custom", prompt: "L'été — a blue bird\r\non a branch", aspect: .landscape, quality: .high)

    func testGenerationPostsJSONToSelectedVersionedBase() throws {
        let r = try ImageStudioWire.request(base: base, key: "fixture", recipe: recipe, editPNG: nil)
        XCTAssertEqual(r.url?.absoluteString, "https://images.example/proxy/v1/images/generations")
        XCTAssertEqual(r.httpMethod, "POST"); XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let fields = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(r.httpBody)) as? [String: Any])
        XCTAssertEqual(fields["prompt"] as? String, recipe.prompt); XCTAssertEqual(fields["model"] as? String, recipe.model)
        XCTAssertEqual(fields["size"] as? String, "1536x1024"); XCTAssertEqual(fields["quality"] as? String, "high")
        XCTAssertEqual(fields["n"] as? Int, 1); XCTAssertNil(fields["response_format"])
    }

    func testEditPostsBinaryPNGWithMatchingMultipartBoundary() throws {
        let png = Data([137,80,78,71,13,10,26,10,0,255,12])
        let r = try ImageStudioWire.request(base: base, key: "", recipe: recipe, editPNG: png)
        XCTAssertEqual(r.url?.path, "/proxy/v1/images/edits"); XCTAssertNil(r.value(forHTTPHeaderField: "Authorization"))
        let type = try XCTUnwrap(r.value(forHTTPHeaderField: "Content-Type"))
        XCTAssertTrue(type.hasPrefix("multipart/form-data; boundary="))
        let boundary = String(type.dropFirst("multipart/form-data; boundary=".count)), body = try XCTUnwrap(r.httpBody)
        for (name, value) in [("model", recipe.model), ("prompt", recipe.prompt), ("size", "1536x1024"), ("quality", "high"), ("n", "1")] {
            let part = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
            XCTAssertNotNil(body.range(of: part))
        }
        var tail = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"input.png\"\r\nContent-Type: image/png\r\n\r\n".utf8)
        tail.append(png); tail.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)
        XCTAssertEqual(Data(body.suffix(tail.count)), tail)
    }

    func testRejectsInvalidRequestsAndMalformedOrUnsafeResults() throws {
        for invalid in [ImageStudioRecipe(model: "", prompt: "image"), .init(model: "bad\nid", prompt: "image"), .init(model: "m", prompt: " \t"), .init(model: "m", prompt: String(repeating: "é", count: 16_001))] {
            XCTAssertThrowsError(try ImageStudioWire.request(base: base, key: "", recipe: invalid, editPNG: nil))
        }
        XCTAssertThrowsError(try ImageStudioWire.request(base: "http://wrong.test/v1", key: "k", recipe: recipe, editPNG: nil))
        XCTAssertThrowsError(try ImageStudioWire.request(base: base, key: "a\r\nb", recipe: recipe, editPNG: nil))
        XCTAssertThrowsError(try ImageStudioWire.request(base: base, key: "", recipe: recipe, editPNG: Data([1,2,3])))
        for unsafe in ["http://cdn.test/x", "file:///tmp/a", "https://user:pass@cdn.test/p", "//cdn.test/a", "https://cdn.test/a#fragment"] {
            let response = try JSONSerialization.data(withJSONObject: ["data": [["url": unsafe]]])
            XCTAssertThrowsError(try ImageStudioWire.result(response)) { XCTAssertEqual($0 as? ImageStudioError, .unsafeURL) }
        }
        for invalid in [#"{"data":[]}"#, #"{"data":[{}]}"#, #"{"data":[{"b64_json":"???"}]}"#, #"{"error":{"message":"private server detail"}}"#] {
            XCTAssertThrowsError(try ImageStudioWire.result(Data(invalid.utf8))) { XCTAssertEqual($0 as? ImageStudioError, .badResponse) }
        }
        XCTAssertEqual(try ImageStudioWire.result(Data(#"{"data":[{"b64_json":"AQID"}]}"#.utf8)), .bytes(Data([1,2,3])))
    }

    func testSignedDownloadNeverReceivesCredentialsOrPromptEvenOnSameHost() async throws {
        for host in ["images.example", "cdn.example"] {
            let url = "https://" + host + "/output?signature=opaque"
            let json = try JSONSerialization.data(withJSONObject: ["data": [["url": url]]])
            let transport = ImageRecordingTransport(responses: [json, Data([4,5,6])])
            let bytes = try await ImageStudioClient(transport: transport).render(base: base, key: "provider-only", recipe: recipe, editPNG: nil)
            XCTAssertEqual(bytes, Data([4,5,6]))
            let requests = await transport.requests, limits = await transport.limits
            XCTAssertEqual(limits, [ImageStudioWire.maxJSONBytes, ImageStudioWire.maxImageBytes]); XCTAssertEqual(requests.count, 2)
            XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer provider-only")
            let download = try XCTUnwrap(requests.last)
            XCTAssertEqual(download.url?.absoluteString, url); XCTAssertEqual(download.httpMethod, "GET"); XCTAssertNil(download.httpBody)
            XCTAssertNil(download.value(forHTTPHeaderField: "Authorization")); XCTAssertNil(download.value(forHTTPHeaderField: "Cookie"))
        }
    }

    func testProviderCannotReflectItsKeyIntoTheDownloadAddress() async throws {
        let response = Data(#"{"data":[{"url":"https://cdn.example/image?token=private%2Dfixture"}]}"#.utf8)
        let transport = ImageRecordingTransport(responses: [response])
        do { _ = try await ImageStudioClient(transport: transport).render(base: base, key: "private-fixture", recipe: recipe, editPNG: nil); XCTFail("Sent a credential-bearing download") }
        catch { XCTAssertEqual(error as? ImageStudioError, .unsafeURL) }
        let requests = await transport.requests; XCTAssertEqual(requests.count, 1)
    }
}

private actor ImageRecordingTransport: ImageStudioTransport {
    var responses: [Data]
    var requests: [URLRequest] = []
    var limits: [Int] = []
    init(responses: [Data]) { self.responses = responses }
    func load(_ request: URLRequest, limit: Int) async throws -> Data {
        requests.append(request); limits.append(limit)
        guard !responses.isEmpty else { throw ImageStudioError.badResponse }; return responses.removeFirst()
    }
}
