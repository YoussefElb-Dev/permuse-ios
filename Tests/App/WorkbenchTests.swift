import Combine
import Foundation
import XCTest
@testable import Permuse

@MainActor final class AppWorkbenchTests: XCTestCase {
    private let savedImage = Data([1, 2, 3])

    private func savedStudio(client: PortalServing = WorkbenchPortal()) throws -> Studio {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let disk = ShelfDisk(folder: folder)
        let imageID = try disk.storeImage(savedImage)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        var provider = Provider(name: "Lab", base: "https://fixture.example/v1")
        provider.useManual("lab/model")
        let route = ChatRoute(providerID: provider.id, providerName: provider.name, model: "lab/model")
        let desk = Desk(name: "Research", instructions: "Cite sources")
        let source = ChatThread(reasoningEffort: .high, instructions: desk.instructions, project: desk.id,
                                route: route, title: "Saved conversation", messages: [
            Entry(role: .user, text: "First question"),
            Entry(role: .assistant, text: "First answer\nShared excerpt", model: "lab/original"),
            Entry(role: .user, text: "Explain the image", imageID: imageID),
            Entry(role: .assistant, text: "Old answer\nShared excerpt")
        ])
        try disk.save(Library(providers: [provider], chosen: provider.id, threads: [source],
                              lastThread: source.id, workbench: Workbench(desks: [desk])))
        return Studio(disk: disk, vault: MemoryVault(), client: client)
    }

    private func sendAndWait(_ studio: Studio) async throws -> Entry {
        studio.send()
        let finished = expectation(description: "Local reply finished")
        let observation = studio.$working.first { $0 == nil }.sink { _ in finished.fulfill() }
        defer { observation.cancel() }
        await fulfillment(of: [finished], timeout: 5)
        let reply = try XCTUnwrap(studio.thread?.messages.last)
        XCTAssertEqual(reply.state, .complete)
        XCTAssertEqual(reply.text, "Fixture reply")
        return reply
    }

    func testTemporaryReplyBookmarkAndCheckpointLeaveExistingShelfUntouched() async throws {
        let permanent = try savedStudio(), disk = permanent.disk
        let before = try Data(contentsOf: disk.file)
        let files = try FileManager.default.contentsOfDirectory(atPath: disk.folder.path).sorted()
        let temporary = permanent.temporary()
        XCTAssertTrue(temporary.library.threads.isEmpty)
        XCTAssertEqual(temporary.routeModel, permanent.routeModel)
        temporary.draft = "Private question"
        temporary.imageDraft = Data([4, 5, 6])
        let reply = try await sendAndWait(temporary)
        XCTAssertNotNil(temporary.thread?.messages.first?.imageID)
        temporary.bookmark(reply, text: reply.text)
        temporary.checkpoint()

        XCTAssertEqual(try Data(contentsOf: disk.file), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: disk.folder.path).sorted(), files)
    }

    func testTemporaryPhotoOnlyTurnUsesVolatileImageStorage() async throws {
        let portal = WorkbenchPortal(), permanent = try savedStudio(client: portal), disk = permanent.disk
        let before = try Data(contentsOf: disk.file)
        let beforeFiles = try FileManager.default.contentsOfDirectory(atPath: disk.folder.path).sorted()
        let temporary = permanent.temporary()
        temporary.draftPhotos = [Data([7, 8, 9])]

        _ = try await sendAndWait(temporary)

        let row = try XCTUnwrap(temporary.thread?.messages.first(where: { $0.role == .user }))
        XCTAssertTrue(row.text.isEmpty)
        XCTAssertEqual(row.photoIDs.count, 1)
        XCTAssertEqual(try temporary.photoData(try XCTUnwrap(row.photoIDs.first)), Data([7, 8, 9]))
        let context = await portal.lastContext
        XCTAssertEqual(context, [Turn(role: .user, content: "", images: [Data([7, 8, 9])])])
        XCTAssertEqual(try Data(contentsOf: disk.file), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: disk.folder.path).sorted(), beforeFiles)
    }

    func testDeletingTemporaryThreadLeavesSavedAttachmentReadable() throws {
        let permanent = try savedStudio()
        let before = try Data(contentsOf: permanent.disk.file)
        let imageID = try XCTUnwrap(permanent.thread?.messages.compactMap(\.imageID).first)
        let temporary = permanent.temporary()
        temporary.draft = "Discard this thread"
        temporary.send()
        let id = try XCTUnwrap(temporary.working)
        XCTAssertEqual(try Data(contentsOf: permanent.disk.file), before)
        temporary.deleteThread(id)

        XCTAssertEqual(try Data(contentsOf: permanent.disk.file), before)
        XCTAssertEqual(try permanent.disk.image(imageID), savedImage,
                       "Deleting a temporary thread must leave attachments referenced by the saved library intact")
    }

    func testImportingSharedDraftInTemporaryChatCannotReplaceSavedLibrary() throws {
        let permanent = try savedStudio(), disk = permanent.disk
        let before = try Data(contentsOf: disk.file)
        let pending = disk.folder.appendingPathComponent("pending-share.txt")
        try Data("Private shared draft".utf8).write(to: pending)
        let temporary = permanent.temporary()
        temporary.sharedDrafts = [pending]
        temporary.importDraft(pending)

        XCTAssertEqual(try Data(contentsOf: disk.file), before,
                       "A temporary import must never save its private thread over the existing library")
    }

    func testEditPromptPreservesSourceAndResendsOnlyThePrefixAndRevisedPrompt() async throws {
        let portal = WorkbenchPortal(), studio = try savedStudio(client: portal)
        let source = try XCTUnwrap(studio.thread)
        let target = try XCTUnwrap(source.messages.last(where: { $0.role == .user }))
        let prefix = Array(source.messages.prefix(while: { $0.id != target.id }))
        studio.editPrompt(target)
        let fork = try XCTUnwrap(studio.thread)
        XCTAssertNotEqual(fork.id, source.id)
        XCTAssertEqual(fork.parent, source.id)
        XCTAssertEqual(fork.forkEntry, target.id)
        XCTAssertEqual(fork.project, source.project)
        XCTAssertEqual(fork.route, source.route)
        XCTAssertEqual(fork.reasoningEffort, source.reasoningEffort)
        XCTAssertEqual(fork.instructions, source.instructions)
        XCTAssertEqual(fork.messages, prefix)
        XCTAssertEqual(studio.draft, target.text)
        XCTAssertEqual(studio.imageDraft, savedImage)

        studio.draft = "Revised question"
        _ = try await sendAndWait(studio)
        let sent = await portal.lastContext
        XCTAssertEqual(sent.map(\.content), ["Cite sources"] + prefix.map(\.text) + ["Revised question"])
        XCTAssertEqual(sent.map(\.role), [.system, .user, .assistant, .user])
        XCTAssertEqual(sent.last?.image, savedImage)
        let restored = try studio.disk.read()
        XCTAssertEqual(restored.threads.first { $0.id == source.id }, source)
        let revision = try XCTUnwrap(restored.threads.first { $0.id == fork.id })
        XCTAssertEqual(Array(revision.messages.prefix(prefix.count)), prefix)
        XCTAssertEqual(revision.messages.dropFirst(prefix.count).map(\.text), ["Revised question", "Fixture reply"])
    }

    func testBookmarksSurviveRelaunchAndDeduplicateByThreadEntryAndText() throws {
        let studio = try savedStudio(), source = try XCTUnwrap(studio.thread)
        let answer = try XCTUnwrap(source.messages.first { $0.role == .assistant })
        let later = try XCTUnwrap(source.messages.last)
        let excerpt = "Shared excerpt"
        studio.bookmark(answer, text: answer.text)
        studio.bookmark(answer, text: excerpt)
        studio.bookmark(later, text: excerpt)
        studio.branch(at: answer.id, to: source.route)
        let fork = try XCTUnwrap(studio.thread)
        let forkAnswer = try XCTUnwrap(fork.messages.last)
        studio.bookmark(forkAnswer, text: excerpt)

        let clips = studio.bench.clips
        XCTAssertEqual(clips.count, 4)
        XCTAssertEqual(Set(clips.filter { $0.thread == source.id && $0.entry == answer.id }.map(\.text)),
                       Set([answer.text, excerpt]))
        XCTAssertEqual(clips.filter { $0.thread == source.id && $0.entry == later.id }.map(\.text), [excerpt])
        XCTAssertEqual(clips.filter { $0.thread == fork.id && $0.entry == forkAnswer.id }.map(\.text), [excerpt])

        let reopened = Studio(disk: studio.disk, vault: MemoryVault(), client: WorkbenchPortal())
        XCTAssertEqual(reopened.bench.clips, clips)
        reopened.open(source.id)
        reopened.bookmark(answer, text: excerpt)
        XCTAssertEqual(reopened.bench.clips, clips)
        XCTAssertEqual(try reopened.disk.read().workbench?.clips, clips)
    }
}

private actor WorkbenchPortal: PortalServing {
    private(set) var lastContext: [Turn] = []
    func discover(base: URL, key: String) async throws -> [String] { ["lab/model"] }
    func reply(base: URL, key: String, model: String, context: [Turn], stream: Bool, effort: ReasoningEffort?,
               requestUsage: Bool, receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        lastContext = context
        await receive("Fixture reply")
        return ReplyInfo(model: model, usage: .init(prompt_tokens: 3, completion_tokens: 2, total_tokens: 5))
    }
}
