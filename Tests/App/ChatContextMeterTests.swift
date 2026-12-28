import XCTest
@testable import Permuse

@MainActor final class ChatContextMeterTests: XCTestCase {
    func testUserLimitIsScopedAndReportedWindowWins() {
        var provider = Provider(name: "Test", base: "https://fixture.example/v1")
        let other = Provider(name: "Other", base: provider.base)
        let data = ContextWindowSettings.update(provider: provider, model: "first", data: Data(), value: 8192)
        XCTAssertEqual(ContextWindowSettings.limit(provider: provider, model: "first", data: data), 8192)
        XCTAssertNil(ContextWindowSettings.limit(provider: other, model: "first", data: data))
        XCTAssertNil(ContextWindowSettings.limit(provider: provider, model: "second", data: data))
        let cleared = ContextWindowSettings.update(provider: provider, model: "first", data: data, value: nil)
        XCTAssertNil(ContextWindowSettings.limit(provider: provider, model: "first", data: cleared))
        provider.modelCapabilities = ["first": ModelCapabilities(contextWindow: 4096)]
        XCTAssertEqual(ContextWindowSettings.limit(provider: provider, model: "first", data: data), 4096)
    }

    func testSummaryPreviewAndUndoRespectManualExclusionsAndLeaveDraftUnchanged() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("model")
        let omitted = Entry(role: .user, text: "Do not send")
        let first = Entry(role: .user, text: "Photo", imageID: UUID())
        let last = Entry(role: .user, text: "Recent")
        let chat = ChatThread(route: .init(providerID: provider.id, providerName: provider.name, model: "model"),
                              messages: [omitted, first, last])
        try disk.save(Library(providers: [provider], chosen: provider.id, threads: [chat], lastThread: chat.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draft = "My question"
        studio.excludedTurnIDs = [omitted.id]
        let stale = try XCTUnwrap(ChatContextSummary(threadID: chat.id, epoch: studio.privacyEpoch, source: [omitted], text: "Unsafe"))
        XCTAssertFalse(studio.useContextSummary(stale))
        let summary = try XCTUnwrap(ChatContextSummary(threadID: chat.id, epoch: studio.privacyEpoch, source: [first], text: "Reviewed"))
        XCTAssertTrue(studio.useContextSummary(summary))
        XCTAssertEqual(studio.draft, "My question")
        let review = try studio.prepareReviewedSend()
        XCTAssertEqual(review.turns.map(\.content), [summary.reference.text, "Recent", "My question"])
        XCTAssertEqual(review.history, studio.includedHistory)
        XCTAssertEqual(review.historyPhotos, 0)
        XCTAssertEqual(try disk.read().threads.first?.messages, chat.messages)
        studio.excludedTurnIDs.insert(last.id)
        studio.undoContextSummary()
        XCTAssertNil(studio.activeContextSummary)
        XCTAssertEqual(studio.includedHistory, [first])
        XCTAssertEqual(studio.excludedTurnIDs, [omitted.id, last.id])
        XCTAssertEqual(studio.draft, "My question")
    }
}
