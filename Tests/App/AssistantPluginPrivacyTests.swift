import Foundation
import XCTest
@testable import Permuse

final class AssistantPluginPrivacyTests: XCTestCase {
    func testOptionalPluginCredentialIsPairedWithEndpointAndCanBeForgotten() throws {
        let service = AssistantPluginCredentials.service
        XCTAssertNotEqual(service, KeychainVault().service)
        let vault = KeychainVault(service: service + ".tests." + UUID().uuidString)
        let credentials = AssistantPluginCredentials(vault: vault)
        defer { try? credentials.forget() }
        let endpoint = try AssistantPluginEndpoint("https://one.example/mcp")
        XCTAssertNil(try credentials.load())
        try credentials.save(endpoint: endpoint, token: "fixture-token")
        var form = AssistantPluginConnectionForm()
        form.load(try XCTUnwrap(credentials.load()))
        XCTAssertEqual(form.address, endpoint.url.absoluteString)
        XCTAssertEqual(form.token, "fixture-token")
        form.editAddress("https://one.example/other")
        XCTAssertEqual(form.token, "")
        try credentials.save(endpoint: endpoint, token: "")
        XCTAssertEqual(try credentials.load()?.token, "")
        try credentials.forget()
        XCTAssertNil(try credentials.load())
    }

    func testOnlyExplicitlyAddedEditedOutputReachesDraftOnce() throws {
        var draft = [String](), review = AssistantPluginDraftReview(text: "private original")
        review.text = "edited selection"
        XCTAssertTrue(draft.isEmpty)
        XCTAssertThrowsError(try review.add { _ in throw AssistantPluginError("Draft locked") })
        XCTAssertFalse(review.added)
        XCTAssertEqual(review.text, "edited selection")
        try review.add { draft.append($0) }
        try review.add { draft.append($0) }
        XCTAssertEqual(draft, ["edited selection"])
        var empty = AssistantPluginDraftReview(text: " \n ")
        try empty.add { _ in XCTFail("Blank content appended") }
    }
}
