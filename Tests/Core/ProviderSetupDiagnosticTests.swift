import Foundation
import XCTest
@testable import PermuseCore

private final class SetupHTTPFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!, parts = url.pathComponents
        let response = HTTPURLResponse(url: url, statusCode: Int(parts[1])!, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        let body = #"{"error":{"code":"\#(parts[2])","message":"PRIVATE_KEY PRIVATE_FILENAME"}}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
}

final class ProviderSetupDiagnosticTests: XCTestCase {
    func testSetupErrorsUseStatusAndRecognizedCodesButNeverEchoTheBody() async throws {
        let service = PortalClient(configuration: {
            let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [SetupHTTPFixture.self]; return c
        })
        for (status, code, op, expected) in [
            (404, "unknown", ProviderSetupOperation.catalog, "manual"),
            (401, "model_not_found", .catalog, "key"), (403, "unknown", .catalog, "permission"),
            (429, "unknown", .reply, "quota"), (404, "model_not_found", .reply, "exact model ID"),
            (400, "unsupported_parameter", .reply, "compatibility"), (404, "unknown", .reply, "chat endpoint"),
            (400, "PRIVATE_CODE", .reply, "400")
        ] {
            let url = try XCTUnwrap(URL(string: "https://fixture.invalid/\(status)/\(code)"))
            do {
                if op == .catalog { _ = try await service.discover(base: url, key: "") }
                else { _ = try await service.reply(base: url, key: "", model: "sample", context: [], stream: false, effort: nil, requestUsage: false) { _ in } }
                XCTFail("Expected an HTTP error")
            } catch {
                let message = ProviderSetupDiagnostic.message(for: error, operation: op)
                XCTAssertTrue(message.contains(expected), message); XCTAssertFalse(message.contains("PRIVATE"))
            }
        }
    }

    func testImageGuidanceIsSpecificToImageRequests() {
        let status = PortalError.status(413)
        XCTAssertTrue(ProviderSetupDiagnostic.message(for: status, operation: .reply, includesImages: true).contains("fewer photos"))
        XCTAssertFalse(ProviderSetupDiagnostic.message(for: status, operation: .reply).contains("photos"))
        XCTAssertTrue(ProviderSetupDiagnostic.message(for: PortalError.status(422), operation: .reply, includesImages: true).contains("image input"))
        XCTAssertTrue(ProviderSetupDiagnostic.message(for: PortalError.status(401), operation: .reply, includesImages: true).contains("key"))
    }

    func testTransportErrorsRespectOperationAndDoNotEchoURLs() {
        let error = URLError(.cannotConnectToHost, userInfo: [NSLocalizedDescriptionKey: "PRIVATE_HOST"])
        let offline = ProviderSetupDiagnostic.message(for: error, operation: .catalog)
        XCTAssertTrue(offline.contains("reach")); XCTAssertFalse(offline.contains("PRIVATE"))
        let timedOut = URLError(.timedOut)
        XCTAssertTrue(ProviderSetupDiagnostic.message(for: timedOut, operation: .reply).contains("charged"))
        XCTAssertFalse(ProviderSetupDiagnostic.message(for: timedOut, operation: .catalog).contains("charged"))
        XCTAssertTrue(ProviderSetupDiagnostic.message(for: PortalError.badBase, operation: .catalog).contains("HTTPS"))
    }
}
