import Foundation
import XCTest
@testable import Permuse

final class AssistantPluginPrivacyTests: XCTestCase {
    @MainActor func testThreadSwitchAndRelockBlockOldResultWithoutChangingDraft() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let route = ChatRoute(providerID: UUID(), providerName: "Fixture", model: "local")
        let first = ChatThread(route: route), other = ChatThread(route: route)
        try disk.save(Library(threads: [first, other], lastThread: first.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService(), privacy: ProjectPrivacy(protectedProjects: [UUID()]))
        let origin = AssistantPluginDraftOrigin(studio)
        try origin.append("edited", to: studio)
        XCTAssertEqual(studio.draft, "edited")
        studio.open(other.id)
        studio.draft = "other draft"
        XCTAssertThrowsError(try origin.append("old result", to: studio))
        XCTAssertEqual(studio.draft, "other draft")
        let beforeLock = AssistantPluginDraftOrigin(studio)
        studio.relockProjects()
        XCTAssertEqual(studio.thread?.id, other.id)
        XCTAssertThrowsError(try beforeLock.append("pre-lock result", to: studio))
        XCTAssertEqual(studio.draft, "other draft")
    }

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
