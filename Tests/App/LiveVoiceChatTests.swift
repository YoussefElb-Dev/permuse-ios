import XCTest
@testable import Permuse

@MainActor final class LiveVoiceChatTests: XCTestCase {
    private func fixture(client: LiveVoiceFixture = LiveVoiceFixture(), vault: LiveVoiceVault = LiveVoiceVault()) -> Studio {
        var provider = Provider(name: "Test", base: "https://fixture.example/v1")
        provider.useManual("test/model")
        let library = Library(providers: [provider], chosen: provider.id)
        return Studio(disk: ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
                      vault: vault, client: client, temporary: library)
    }

    func testUsesAuthenticatedStudioSendAndPinsTheCreatedChat() async throws {
        let client = LiveVoiceFixture(), studio = fixture(client: client)
        let newChat = try XCTUnwrap(LiveVoiceDestination(studio))
        let sent = try LiveVoiceChat.send("  Hello  ", to: newChat, in: studio)
        XCTAssertEqual(studio.working, sent.thread); XCTAssertEqual(studio.thread?.messages.last?.id, sent.reply)
        for _ in 0..<100 { if studio.working == nil { break }; try await Task.sleep(for: .milliseconds(15)) }
        XCTAssertEqual(studio.thread?.messages.map(\.text), ["Hello", "Test reply"])
        XCTAssertEqual(studio.thread?.messages.last?.state, .complete)
        XCTAssertThrowsError(try LiveVoiceChat.send("Wrong destination", to: newChat, in: studio))
        let calls = await client.calls
        XCTAssertEqual(calls.count, 1); XCTAssertEqual(calls.first?.key, "unit-test"); XCTAssertEqual(calls.first?.model, "test/model")
        XCTAssertEqual(calls.first?.words, ["Hello"]); XCTAssertEqual(studio.draft, "")
    }

    func testExistingTextOrAttachmentsAreNeverSentOrOverwritten() throws {
        let studio = fixture(), target = try XCTUnwrap(LiveVoiceDestination(studio))
        studio.draft = "My unsent thought"
        XCTAssertThrowsError(try LiveVoiceChat.send("Heard words", to: target, in: studio))
        XCTAssertEqual(studio.draft, "My unsent thought")
        studio.draft = ""; studio.imageDraft = Data([1, 2])
        XCTAssertThrowsError(try LiveVoiceChat.send("Heard words", to: target, in: studio))
        XCTAssertEqual(studio.imageDraft, Data([1, 2]))
        studio.imageDraft = nil; let file = UploadContent(name: "private", mime: "text/plain", data: Data([3]))
        studio.uploadDraft = file
        XCTAssertThrowsError(try LiveVoiceChat.send("Heard words", to: target, in: studio))
        XCTAssertEqual(studio.uploadDraft, file); XCTAssertNil(studio.working); XCTAssertNil(studio.thread)
    }

    func testStartupFailureRestoresTheUntouchedComposer() async throws {
        let client = LiveVoiceFixture(), studio = fixture(client: client, vault: LiveVoiceVault(locked: true))
        let target = try XCTUnwrap(LiveVoiceDestination(studio))
        XCTAssertThrowsError(try LiveVoiceChat.send("Private words", to: target, in: studio))
        XCTAssertEqual(studio.draft, ""); XCTAssertNil(studio.thread); XCTAssertNil(studio.working)
        let calls = await client.calls; XCTAssertTrue(calls.isEmpty)
    }

    func testCancelOnlyStopsTheOwnedReplyEvenIfTheThreadIDIsReused() throws {
        let studio = fixture(client: LiveVoiceFixture(hold: true))
        defer { studio.stop() }
        let first = try LiveVoiceChat.send("First", to: try XCTUnwrap(LiveVoiceDestination(studio)), in: studio)
        LiveVoiceChat.cancel(first, in: studio); XCTAssertEqual(studio.thread?.messages.last?.state, .stopped)
        let second = try LiveVoiceChat.send("Second", to: try XCTUnwrap(LiveVoiceDestination(studio)), in: studio)
        XCTAssertEqual(first.thread, second.thread); XCTAssertNotEqual(first.reply, second.reply)
        LiveVoiceChat.cancel(first, in: studio); XCTAssertEqual(studio.working, second.thread)
        XCTAssertEqual(studio.thread?.messages.last?.state, .writing)
        LiveVoiceChat.cancel(second, in: studio); XCTAssertNil(studio.working)
    }

    func testBackgroundStopsThePendingTurnAndForegroundNeverStartsCapture() async throws {
        let client = LiveVoiceFixture(hold: true), studio = fixture(client: client), session = LiveVoiceSession(deviceAvailable: { true })
        session.appear(in: studio, phase: .active)
        session.typed = "A typed turn"; session.sendTyped()
        let reply = try XCTUnwrap(studio.thread?.messages.last?.id)
        XCTAssertEqual(session.turns.phase, .waiting(reply, .keyboard)); XCTAssertEqual(session.mic.phase, .idle)
        for _ in 0..<100 {
            let calls = await client.calls
            if !calls.isEmpty { break }; try await Task.sleep(for: .milliseconds(10))
        }
        session.typed = "Unsent turn"; session.changeScene(.background)
        XCTAssertTrue(session.typed.isEmpty); XCTAssertEqual(session.turns.phase, .stopped)
        XCTAssertNil(studio.working); XCTAssertEqual(studio.thread?.messages.last?.state, .stopped)
        session.changeScene(.active); session.refresh()
        XCTAssertEqual(session.mic.phase, .idle); XCTAssertEqual(session.turns.phase, .stopped)
        session.leave(); let calls = await client.calls; XCTAssertEqual(calls.map(\.words), [["A typed turn"]])
    }

    func testProviderFailurePausesWithoutAnotherAttempt() async throws {
        let client = LiveVoiceFixture(fail: true), studio = fixture(client: client), session = LiveVoiceSession(deviceAvailable: { true })
        session.appear(in: studio, phase: .active); session.typed = "One request"; session.sendTyped()
        for _ in 0..<100 { if studio.working == nil { break }; try await Task.sleep(for: .milliseconds(15)) }
        session.refresh(); session.refresh()
        XCTAssertEqual(studio.thread?.messages.last?.state, .failed); XCTAssertEqual(session.turns.phase, .paused)
        XCTAssertNotNil(session.notice); XCTAssertEqual(session.mic.phase, .idle)
        let calls = await client.calls; XCTAssertEqual(calls.map(\.words), [["One request"]]); session.leave()
    }

    func testProtectedDataBecomingUnavailableBlocksTypedSendWithoutOpeningTheMic() async {
        let client = LiveVoiceFixture(), studio = fixture(client: client), session = LiveVoiceSession(deviceAvailable: { false })
        session.appear(in: studio, phase: .active); session.typed = "Private turn"; session.sendTyped()
        XCTAssertTrue(session.typed.isEmpty); XCTAssertEqual(session.turns.phase, .stopped); XCTAssertEqual(session.mic.phase, .idle)
        XCTAssertNil(studio.thread); let calls = await client.calls; XCTAssertTrue(calls.isEmpty); session.leave()
    }
}

private struct LiveVoiceVault: TokenVault {
    var locked = false
    func get(_ id: UUID) throws -> String { if locked { throw LocalFailure("Vault locked") }; return "unit-test" }
    func set(_ value: String, for id: UUID) throws {}
    func remove(_ id: UUID) throws {}
}

private actor LiveVoiceFixture: PortalServing {
    struct Call: Sendable { let key: String; let model: String; let words: [String] }
    private(set) var calls: [Call] = []
    let hold: Bool, fail: Bool
    init(hold: Bool = false, fail: Bool = false) { self.hold = hold; self.fail = fail }
    func discover(base: URL, key: String) async throws -> [String] { ["test/model"] }
    func reply(base: URL, key: String, model: String, context: [Turn], stream: Bool, effort: ReasoningEffort?,
               requestUsage: Bool, receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        calls.append(Call(key: key, model: model, words: context.map(\.content)))
        if fail { throw URLError(.notConnectedToInternet) }
        if hold { try await Task.sleep(for: .seconds(30)) }
        await receive("Test reply"); return ReplyInfo()
    }
}
