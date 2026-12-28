import XCTest
@testable import Permuse

@MainActor final class ChatControlTests: XCTestCase {
    private func workspace(_ messages: [Entry] = [], client: ChatControlRecorder = ChatControlRecorder()) throws -> Studio {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let disk = ShelfDisk(folder: folder)
        var provider = Provider(name: "Source", base: "https://source.example/v1")
        provider.useManual("first")
        var second = Provider(name: "Destination", base: "https://destination.example/v1")
        second.updateCatalog(["favorite", "text-only", "unstarred"])
        second.favorites = ["favorite", "text-only"]
        second.modelCapabilities = ["text-only": ModelCapabilities(supportsImages: false)]
        let route = ChatRoute(providerID: provider.id, providerName: provider.name, model: "first")
        let chat = ChatThread(instructions: "Original instructions", route: route, messages: messages)
        try disk.save(Library(providers: [provider, second], chosen: provider.id, threads: [chat], lastThread: chat.id))
        return Studio(disk: disk, vault: MemoryVault(), client: client)
    }

    private func finish(_ studio: Studio) async throws {
        for _ in 0..<100 {
            if studio.working == nil { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("The local reply did not complete.")
    }

    func testQueuePersistsOrderAndMovesOneItemToAnEmptyDraftWithoutSending() async throws {
        let client = ChatControlRecorder()
        let studio = try workspace(client: client)
        studio.draft = "First question"
        studio.send()
        XCTAssertTrue(studio.busyHere)
        // Do all actions on the main actor before yielding to the fixture reply.
        studio.draft = "Follow-up one"
        studio.draftPhotos = [Data([8])]
        XCTAssertFalse(studio.enqueueFollowUp())
        XCTAssertEqual(studio.draft, "Follow-up one")
        studio.draftPhotos = []
        XCTAssertTrue(studio.enqueueFollowUp())
        XCTAssertTrue(studio.draft.isEmpty)
        studio.draft = "Follow-up two"
        XCTAssertTrue(studio.enqueueFollowUp())
        let first = try XCTUnwrap(studio.followUps.first)
        let second = try XCTUnwrap(studio.followUps.last)
        XCTAssertEqual([first.text, second.text], ["Follow-up one", "Follow-up two"])
        XCTAssertTrue(studio.updateFollowUps([second, first]))
        try await finish(studio)
        let restored = Studio(disk: studio.disk, vault: MemoryVault(), client: client)
        XCTAssertEqual(restored.followUps, [second, first])
        XCTAssertTrue(restored.allowsQueueAdvance(second.text))
        XCTAssertFalse(restored.allowsQueueAdvance("/calc 2 + 2"))
        restored.pendingPhotoImports.insert(UUID())
        XCTAssertFalse(restored.allowsQueueAdvance(second.text))
        XCTAssertFalse(restored.loadFollowUp(second.id))
        restored.pendingPhotoImports.removeAll()
        restored.draft = "Keep this draft"
        XCTAssertFalse(restored.loadFollowUp(second.id))
        XCTAssertEqual(restored.draft, "Keep this draft")
        restored.draft = ""
        XCTAssertTrue(restored.loadFollowUp(second.id))
        let saved = try restored.disk.read()
        let thread = try XCTUnwrap(saved.threads.first)
        XCTAssertEqual(thread.followUps, [first])
        XCTAssertEqual(saved.draftText?[thread.id.uuidString], second.text)
        let requests = await client.requests
        XCTAssertEqual(requests.map { $0.last?.content }, ["First question"])
    }

    func testPendingSendIsInvalidatedByChangesToDraftMediaContextEffortOrSession() throws {
        let prompt = Entry(role: .user, text: "Earlier question")
        let studio = try workspace([prompt])
        studio.draft = "Ready"
        let held = try XCTUnwrap(PendingChatSend(studio, queued: false))
        XCTAssertTrue(held.matches(studio))
        studio.composerText = "Revised"
        XCTAssertFalse(held.matches(studio))
        studio.composerText = "Ready"
        studio.draftPhotos = [Data([9])]
        XCTAssertFalse(held.matches(studio))
        studio.draftPhotos = []
        studio.uploadDraft = UploadContent(name: "photo.jpg", mime: "image/jpeg", data: Data([4]))
        XCTAssertFalse(held.matches(studio))
        studio.uploadDraft = nil
        studio.excludedTurnIDs = [prompt.id]
        XCTAssertFalse(held.matches(studio))
        studio.excludedTurnIDs = []
        studio.includeInstructions = false
        XCTAssertFalse(held.matches(studio))
        studio.includeInstructions = true
        studio.setEffort(.high)
        XCTAssertFalse(held.matches(studio))
        let queued = try XCTUnwrap(PendingChatSend(studio, queued: true))
        XCTAssertTrue(queued.matches(studio))
        studio.draft = "Ready"
        XCTAssertFalse(queued.matches(studio), "A replaced draft can contain the same words.")
        XCTAssertNil(studio.working)
        XCTAssertEqual(studio.thread?.messages, [prompt])
    }

    func testSwitchingToFavoriteCopiesOnlyDraftAndPreservesTheSourceConversation() throws {
        let history = [Entry(role: .user, text: "Private history"), Entry(role: .assistant, text: "Private reply")]
        let studio = try workspace(history)
        let original = try XCTUnwrap(studio.thread)
        let provider = try XCTUnwrap(studio.library.providers.last)
        func route(_ id: String) -> ChatRoute {
            ChatRoute(providerID: provider.id, providerName: provider.name, model: id)
        }
        studio.draft = "Unsent question"
        studio.draftPhotos = [Data([3])]
        let held = try XCTUnwrap(PendingChatSend(studio, queued: false))
        XCTAssertThrowsError(try studio.switchToFavorite(route("unstarred")))
        XCTAssertThrowsError(try studio.switchToFavorite(route("text-only")))
        XCTAssertEqual(studio.thread?.id, original.id)
        try studio.switchToFavorite(route("favorite"))
        XCTAssertFalse(held.matches(studio))
        XCTAssertNotEqual(studio.thread?.id, original.id)
        XCTAssertEqual(studio.thread?.route, route("favorite"))
        XCTAssertEqual(studio.thread?.messages, [])
        let preview = try studio.prepareReviewedSend()
        XCTAssertEqual(preview.turns, [Turn(role: .user, content: "Unsent question", images: [Data([3])])])
        XCTAssertTrue(studio.open(original.id))
        XCTAssertEqual(studio.thread?.messages, history)
        XCTAssertEqual(studio.thread?.route, original.route)
        XCTAssertEqual(studio.draft, "Unsent question")
        XCTAssertEqual(studio.draftPhotos, [Data([3])])
        XCTAssertNil(studio.working)
    }

    func testRegenerationRechecksOmissionsRetainsBothRepliesAndDoesNotUseLiveDraft() async throws {
        let client = ChatControlRecorder()
        // The missing photo would fail even during preview if the omitted turn were loaded.
        let hidden = Entry(role: .user, text: "Excluded at send", imageID: UUID())
        let recent = Entry(role: .user, text: "Exclude during regeneration")
        let studio = try workspace([hidden, recent], client: client)
        studio.includeInstructions = false
        studio.excludedTurnIDs = [hidden.id]
        studio.draft = "Original prompt"
        studio.draftPhotos = [Data([1])]
        studio.send()
        try await finish(studio)
        let original = try XCTUnwrap(studio.thread?.messages.last)
        XCTAssertEqual(original.text, "Answer 1")
        studio.draft = "Do not send"
        studio.draftPhotos = [Data([2])]
        let stale = try studio.prepareRegeneration(original.id)
        XCTAssertEqual(stale.turns.map(\.content), [recent.text, "Original prompt"])
        XCTAssertFalse(studio.allowsQueueAdvance("Another question"))
        studio.excludedTurnIDs = [recent.id]
        XCTAssertThrowsError(try studio.regenerate(original.id, approved: stale))
        let reviewed = try studio.prepareRegeneration(original.id)
        XCTAssertEqual(reviewed.turns, [Turn(role: .user, content: "Original prompt", images: [Data([1])])])
        try studio.regenerate(original.id, approved: reviewed)
        try await finish(studio)
        let requests = await client.requests
        XCTAssertEqual(requests, [stale.turns, reviewed.turns])
        XCTAssertEqual(studio.thread?.messages.count, 4)
        XCTAssertEqual(studio.thread?.messages.last?.id, original.id)
        XCTAssertEqual(studio.thread?.messages.last?.text, "Answer 2")
        XCTAssertEqual(studio.thread?.messages.last?.versions?.others.map(\.text), ["Answer 1"])
        XCTAssertNil(studio.shieldApproval)
        studio.selectReplyVersion(entryID: original.id, position: 0)
        let restored = Studio(disk: studio.disk, vault: MemoryVault(), client: client)
        XCTAssertEqual(restored.thread?.messages.last?.text, "Answer 1")
        XCTAssertEqual(try restored.prepareRegeneration(original.id).turns, stale.turns)
        restored.selectReplyVersion(entryID: original.id, position: 1)
        XCTAssertEqual(restored.thread?.messages.last?.text, "Answer 2")
        XCTAssertEqual(try restored.prepareRegeneration(original.id).turns, reviewed.turns)
        XCTAssertEqual(restored.draft, "Do not send")
        XCTAssertEqual(restored.draftPhotos, [Data([2])])
    }

    func testInterruptedRegenerationRestoresLegacyReplyAndNeverReplaysOlderTurns() throws {
        let source = Entry(role: .user, text: "Prompt")
        let answer = Entry(role: .assistant, text: "Keep me", model: "first")
        let studio = try workspace([Entry(role: .user, text: "Unknown inclusion", imageID: UUID()), source, answer])
        studio.excludedTurnIDs = [source.id]
        XCTAssertThrowsError(try studio.prepareRegeneration(answer.id))
        studio.excludedTurnIDs = []
        let review = try studio.prepareRegeneration(answer.id)
        XCTAssertEqual(review.turns, [Turn(role: .user, content: "Prompt")])
        try studio.regenerate(answer.id, approved: review)
        studio.stop()
        XCTAssertEqual(studio.thread?.messages.last, answer)
        XCTAssertEqual(try studio.disk.read().threads.first?.messages.last, answer)
    }
}

private actor ChatControlRecorder: PortalServing {
    private(set) var requests: [[Turn]] = []

    func discover(base: URL, key: String) async throws -> [String] { ["first"] }

    func reply(base: URL, key: String, model: String, context: [Turn], stream: Bool,
               effort: ReasoningEffort?, requestUsage: Bool,
               receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        requests.append(context)
        await receive("Answer \(requests.count)")
        return ReplyInfo(model: model)
    }
}
