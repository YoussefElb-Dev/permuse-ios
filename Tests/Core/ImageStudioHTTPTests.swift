import Foundation
import XCTest
@testable import PermuseCore

private final class ImageStudioHTTPFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        var status = 200, headers = [String: String](), chunks = [Data]()
        switch url.lastPathComponent {
        case "exact": chunks = [Data([1,2,3]), Data([4])]
        case "overflow": chunks = [Data([1,2,3]), Data([4,5])]
        case "length": headers["Content-Length"] = "5000"
        case "redirect": status = 307; headers["Location"] = "https://other.invalid/receiver"
        default: status = 401; chunks = [Data("private provider details".utf8)]
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in chunks { client?.urlProtocol(self, didLoad: chunk) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class ImageStudioHTTPTests: XCTestCase {
    private let http = ImageStudioHTTP(configuration: {
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [ImageStudioHTTPFixture.self]; return c
    })
    private func request(_ name: String) throws -> URLRequest {
        URLRequest(url: try XCTUnwrap(URL(string: "https://images.invalid/" + name)))
    }
    func testEnforcesDeliveredAndDeclaredLimitsAndAcceptsExactFit() async throws {
        let exact = try await http.load(request("exact"), limit: 4)
        XCTAssertEqual(exact, Data([1,2,3,4]))
        for name in ["length", "overflow"] {
            do { _ = try await http.load(request(name), limit: 4); XCTFail("Accepted oversized " + name) }
            catch { XCTAssertEqual(error as? ImageStudioError, .tooLarge) }
        }
    }
    func testRefusesRedirectAndDoesNotExposeFailureBody() async throws {
        for (name, status) in [("redirect", 307), ("denied", 401)] {
            do { _ = try await http.load(request(name), limit: 100); XCTFail("Unexpected success") }
            catch {
                XCTAssertEqual(error as? PortalError, .status(status))
                XCTAssertFalse(error.localizedDescription.contains("private provider details"))
            }
        }
    }
}
