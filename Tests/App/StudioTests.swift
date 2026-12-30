import XCTest
import CoreLocation
import UserNotifications
@testable import Permuse

@MainActor final class StudioTests: XCTestCase {
    func testVisionProbeUsesOneGeneratedPhotoAndNothingFromChat() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("test")
        try disk.save(Library(providers: [provider], chosen: provider.id))
        let client = EffortRecorder(), studio = Studio(disk: disk, vault: MemoryVault(), client: client)
        studio.draft = "PRIVATE"; studio.draftPhotos = [Data([1])]
        let matched = try await studio.checkVision(provider: provider.id, model: "test")
        XCTAssertFalse(matched, "The fixture's OK is not evidence of vision.")
        let requests = await client.requests
        XCTAssertEqual(requests.count, 1)
        let turns = try XCTUnwrap(requests.first?.context)
        XCTAssertEqual(turns.count, 1); XCTAssertEqual(turns.first?.content, VisionProbe.prompt)
        XCTAssertEqual(turns.first?.images.count, 1)
        XCTAssertTrue(try XCTUnwrap(turns.first?.images.first).starts(with: [255, 216]))
        XCTAssertEqual(studio.draftPhotos, [Data([1])]); XCTAssertEqual(studio.draft, "PRIVATE")
        XCTAssertTrue(studio.library.threads.isEmpty)
    }

    func testDiagnoseVisionReportsMimeBytesAndBoundedReplyPreview() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("test")
        try disk.save(Library(providers: [provider], chosen: provider.id))
        let client = EffortRecorder(), studio = Studio(disk: disk, vault: MemoryVault(), client: client)
        let probe = try await studio.diagnoseVision(provider: provider.id, model: "test")
        XCTAssertFalse(probe.matched)
        XCTAssertEqual(probe.mime, "image/jpeg")
        XCTAssertGreaterThan(probe.imageBytes, 0)
        XCTAssertFalse(probe.replyPreview.isEmpty)
        XCTAssertLessThanOrEqual(probe.replyPreview.count, 160)
    }

    func testPhotoOnlySendAndFollowUpReplayKeepOrderedImages() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("fixture/vision")
        let first = try disk.storeImage(Data([1]))
        let second = try disk.storeImage(Data([2]))
        let chat = ChatThread(route: .init(providerID: provider.id, providerName: provider.name, model: "fixture/vision"), messages: [
            Entry(role: .user, text: "Look", photoIDs: [first, second]),
            Entry(role: .assistant, text: "Two photos")
        ])
        try disk.save(Library(providers: [provider], chosen: provider.id, threads: [chat], lastThread: chat.id))
        let client = EffortRecorder(), studio = Studio(disk: disk, vault: MemoryVault(), client: client)

        studio.draft = "Compare these with the old photos"
        studio.draftPhotos = [Data([3]), Data([4])]
        XCTAssertTrue(studio.canSend)
        studio.send()
        let finished = try await eventually { studio.working == nil }
        XCTAssertTrue(finished)
        let recorded = await client.requests
        let request = try XCTUnwrap(recorded.last)
        XCTAssertEqual(request.context.map(\.content), ["Look", "Two photos", "Compare these with the old photos"])
        XCTAssertEqual(request.context.map(\.images), [[Data([1]), Data([2])], [], [Data([3]), Data([4])]])
        XCTAssertTrue(studio.draftPhotos.isEmpty)
        let sentEntry = try XCTUnwrap(studio.thread?.messages.first(where: { $0.role == .user && $0.text.hasPrefix("Compare") }))
        XCTAssertEqual(sentEntry.photoIDs.count, 2)
        XCTAssertEqual(try sentEntry.photoIDs.map(disk.image), [Data([3]), Data([4])])

        studio.draft = ""
        studio.draftPhotos = [Data([5])]
        XCTAssertTrue(studio.canSend)
        studio.send()
        let finishedAgain = try await eventually { studio.working == nil }
        XCTAssertTrue(finishedAgain)
        let allRequests = await client.requests
        let last = try XCTUnwrap(allRequests.last)
        XCTAssertEqual(last.context.last?.role, .user)
        XCTAssertEqual(last.context.last?.content, "")
        XCTAssertEqual(last.context.last?.images, [Data([5])])
        XCTAssertEqual(studio.thread?.messages.first(where: { $0.role == .user && $0.text.isEmpty })?.photoIDs.count, 1)
    }

    func testReviewedSendUsesFrozenPhotosAndNeverRevivesOmittedTurns() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var p = Provider(name: "Fixture", base: "https://fixture.example/v1"); p.useManual("vision")
        let image = try disk.storeImage(Data([42]))
        let omitted = Entry(role: .user, text: "Older PDF excerpt")
        let chat = ChatThread(route: .init(providerID: p.id, providerName: p.name, model: "vision"), messages: [omitted, Entry(role: .user, text: "Photo", photoIDs: [image])])
        try disk.save(Library(providers: [p], chosen: p.id, threads: [chat], lastThread: chat.id))
        let client = EffortRecorder(), studio = Studio(disk: disk, vault: MemoryVault(), client: client)
        studio.draft = "Compare"; studio.excludedTurnIDs.insert(omitted.id)
        let approved = try studio.prepareReviewedSend()
        studio.draft = "Different"; studio.send(reviewed: approved)
        XCTAssertNil(studio.working); XCTAssertEqual(studio.draft, "Different")
        studio.draft = "Compare"
        try FileManager.default.removeItem(at: disk.folder.appendingPathComponent(image.uuidString + ".jpg"))
        studio.send(reviewed: approved); studio.send(reviewed: approved)
        let finished = try await eventually { studio.working == nil }; XCTAssertTrue(finished)
        let requests = await client.requests
        XCTAssertEqual(requests.count, 1); XCTAssertEqual(requests.first?.context, approved.turns)
        XCTAssertEqual(approved.turns.map(\.content), ["Photo", "Compare"])
        XCTAssertEqual(approved.turns.first?.images, [Data([42])])
    }

    func testSavingPrivateNoteMovesOnlyTextAndNeverAddsModelContext() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var p = Provider(name: "Fixture", base: "https://fixture.invalid/v1"); p.useManual("model")
        try disk.save(Library(providers: [p], chosen: p.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draft = "Private text"; studio.draftPhotos = [Data([1])]
        XCTAssertTrue(studio.saveDraftAsNote(title: "Personal")); XCTAssertEqual(studio.draft, "")
        XCTAssertEqual(studio.draftPhotos, [Data([1])]); XCTAssertEqual(try disk.read().privateNotes?.first?.text, "Private text")
        let request = try studio.prepareReviewedSend(); XCTAssertFalse(request.turns.contains { $0.content.contains("Private text") })
        XCTAssertFalse(studio.temporary().saveDraftAsNote(title: "No persistence"))
    }

    func testSlashCommandLeavesAttachedDraftMediaInTheComposer() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("fixture/vision")
        let disk = ShelfDisk(folder: folder)
        try disk.save(Library(providers: [provider], chosen: provider.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draft = "/help"
        studio.draftPhotos = [Data([1, 2, 3])]
        studio.uploadDraft = UploadContent(name: "notes.txt", mime: "text/plain", data: Data([4, 5]))

        // A command with draft attachments is not a composer command: it must not consume them.
        XCTAssertNil(studio.composerCommand)
        studio.runCommand(.init(destination: .capabilities, input: ""))
        XCTAssertEqual(studio.draft, "/help")
        XCTAssertEqual(studio.draftPhotos, [Data([1, 2, 3])])
        XCTAssertNil(studio.assistantSheet)

        // Without attachments the same command runs and clears only the text.
        studio.uploadDraft = nil
        studio.draftPhotos = []
        XCTAssertEqual(studio.composerCommand?.destination, .capabilities)
        studio.runCommand(.init(destination: .capabilities, input: ""))
    }

    func testFailedLibrarySaveRollsBackPhotoSidecarsAndKeepsDraft() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("fixture/vision")
        provider.fileParts = true
        try disk.save(Library(providers: [provider], chosen: provider.id))
        let client = EffortRecorder(), studio = Studio(disk: disk, vault: MemoryVault(), client: client)
        studio.draft = "Keep this question"
        studio.draftPhotos = [Data([7, 8])]
        studio.uploadDraft = UploadContent(name: "notes.txt", mime: "text/plain", data: Data([9]))

        try FileManager.default.removeItem(at: disk.file)
        try FileManager.default.createDirectory(at: disk.file, withIntermediateDirectories: true)
        studio.send()

        XCTAssertNil(studio.working)
        XCTAssertEqual(studio.draft, "Keep this question")
        XCTAssertEqual(studio.draftPhotos, [Data([7, 8])])
        XCTAssertEqual(studio.uploadDraft?.data, Data([9]))
        XCTAssertNil(studio.thread)
        let files = try FileManager.default.contentsOfDirectory(atPath: disk.folder.path)
        XCTAssertFalse(files.contains { $0.hasSuffix(".jpg") || $0.hasSuffix(".upload") })
        let requests = await client.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testQuotingKeepsTheDraftAndDoesNotSend() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let message = Entry(role: .assistant, text: String(repeating: "A long passage. ", count: 80))
        let chat = ChatThread(route: .init(providerID: UUID(), providerName: "Fixture", model: "fixture/chat"), messages: [message])
        try disk.save(Library(threads: [chat], lastThread: chat.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draft = "Keep my typed reply"
        XCTAssertFalse(studio.quote(message.id, in: UUID()))
        XCTAssertEqual(studio.draft, "Keep my typed reply")
        XCTAssertTrue(studio.quote(message.id, in: chat.id))
        XCTAssertTrue(studio.draft.hasPrefix("Keep my typed reply\n\nQuoted "))
        XCTAssertTrue(studio.draft.contains("> A long passage."))
        XCTAssertTrue(studio.draft.contains("…"))
        XCTAssertLessThan(studio.draft.count, 500)
        XCTAssertNil(studio.working)
        XCTAssertEqual(studio.thread?.messages, [message])
    }

    func testContinuationUsesOnlyTheTailOfTheCurrentLimitedReplyAndWaitsForSend() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var p = Provider(name: "Fixture", base: "https://fixture.example/v1"); p.useManual("fixture/new-model")
        let question = Entry(role: .user, text: "Original request")
        let earlier = Entry(role: .assistant, text: "Earlier tail", state: .stopped, interruption: .length)
        let cut = Entry(role: .assistant, text: "PRIVATE PREFIX" + String(repeating: "🌿", count: 600) + "final", state: .stopped, interruption: .length)
        let chat = ChatThread(route: .init(providerID: p.id, providerName: p.name, model: "fixture/pinned"), messages: [earlier, question, cut])
        try disk.save(Library(providers: [p], chosen: p.id, threads: [chat], lastThread: chat.id))
        let client = EffortRecorder(), studio = Studio(disk: disk, vault: MemoryVault(), client: client)
        XCTAssertFalse(studio.prepareContinuation(cut.id, in: UUID()))
        XCTAssertFalse(studio.prepareContinuation(earlier.id, in: chat.id))
        studio.draft = String(repeating: "a", count: 100_000)
        XCTAssertFalse(studio.prepareContinuation(cut.id, in: chat.id)); XCTAssertEqual(studio.draft.utf8.count, 100_000)
        studio.draft = "Keep my instructions"
        XCTAssertTrue(studio.prepareContinuation(cut.id, in: chat.id))
        let prepared = studio.draft
        XCTAssertTrue(prepared.hasPrefix("Keep my instructions")); XCTAssertTrue(prepared.hasSuffix("final"))
        XCTAssertFalse(prepared.contains("PRIVATE PREFIX")); XCTAssertFalse(prepared.contains("�"))
        XCTAssertTrue(studio.prepareContinuation(cut.id, in: chat.id)); XCTAssertEqual(studio.draft, prepared)
        let before = await client.requests; XCTAssertTrue(before.isEmpty)
        studio.excludedTurnIDs = [question.id]; studio.includeInstructions = false; studio.send()
        let done = try await eventually { studio.working == nil }; XCTAssertTrue(done)
        let sent = await client.requests; XCTAssertEqual(sent.count, 1); XCTAssertEqual(sent.first?.model, "fixture/pinned")
        XCTAssertEqual(sent.first?.context, [Turn(role: .user, content: prepared)])
        XCTAssertFalse(studio.prepareContinuation(cut.id, in: chat.id))
    }

    func testOversizedHistoryCanBeTrimmedWithoutRestoringExcludedDataOrLosingTheDraft() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var p = Provider(name: "Fixture", base: "https://fixture.example/v1"); p.useManual("chat")
        let older = Entry(role: .assistant, text: String(repeating: "🌿", count: ChatInputSize.limit / 4))
        let privateTurn = Entry(role: .assistant, text: "already omitted")
        let entries: [Entry] = [.init(role: .user, text: "first"), older, .init(role: .user, text: "second"),
                                privateTurn, .init(role: .user, text: "third"), .init(role: .user, text: "fourth")]
        let chat = ChatThread(route: .init(providerID: p.id, providerName: p.name, model: "chat"), messages: entries)
        try disk.save(Library(providers: [p], chosen: p.id, threads: [chat], lastThread: chat.id))
        let client = EffortRecorder(), studio = Studio(disk: disk, vault: MemoryVault(), client: client)
        studio.draft = "new question"; studio.excludedTurnIDs = [privateTurn.id]; studio.send()
        XCTAssertTrue(studio.notice?.contains("Send preview") == true); XCTAssertNil(studio.working)
        XCTAssertEqual(studio.draft, "new question"); XCTAssertEqual(studio.thread?.messages.count, entries.count)
        let before = await client.requests; XCTAssertTrue(before.isEmpty)
        studio.keepRecentExchanges(3); studio.send()
        let done = try await eventually { studio.working == nil }; XCTAssertTrue(done)
        let after = await client.requests
        XCTAssertEqual(after.count, 1); XCTAssertEqual(after.first?.context.map { $0.content }, ["second", "third", "fourth", "new question"])
        XCTAssertEqual(studio.thread?.messages.first, entries.first)
    }

    func testFixtureProviderCanBeSavedAndManualFallbackIsKept() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-App-Test-\(UUID().uuidString)")
        let studio = Studio(disk:ShelfDisk(folder:folder),vault:MemoryVault(),client:FixtureService())
        let id = try studio.saveProvider(existing:nil,name:"Lab",base:"https://fixture.example/v1",key:"test-only-key",manual:"lab/pinned",stream:true)
        XCTAssertEqual(studio.provider(id)?.selected,"lab/pinned")
        XCTAssertEqual(studio.provider(id)?.manual,["lab/pinned"])
        try? FileManager.default.removeItem(at:folder)
    }
    func testPinnedRouteSurvivesProviderRemovalAsReadableHistory() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-App-Test-\(UUID().uuidString)")
        let studio = Studio(disk:ShelfDisk(folder:folder),vault:MemoryVault(),client:FixtureService())
        let id = try studio.saveProvider(existing:nil,name:"Lab",base:"https://fixture.example/v1",key:nil,manual:"lab/pinned",stream:true)
        studio.draft = "Keep me"; studio.send(); studio.stop()
        XCTAssertEqual(studio.thread?.messages.first?.text, "Keep me")
        try studio.deleteProvider(id)
        XCTAssertEqual(studio.thread?.route.providerID,id)
        XCTAssertNil(studio.routeProvider)
        try? FileManager.default.removeItem(at:folder)
    }
    private func eventually(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<120 { if condition() { return true }; try await Task.sleep(for: .milliseconds(50)) }; return condition()
    }
    func testCancelPersistsPartialTextAndKeepsKeyOutOfLibrary() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let vault = MemoryVault()
        let studio = Studio(disk: disk, vault: vault, client: FixtureService())
        let id = try studio.saveProvider(existing: nil, name: "Lab", base: "https://fixture.example/v1", key: "local-test-placeholder", manual: "lab/pinned", stream: true)
        studio.draft = "Keep the partial reply"; studio.send()
        let arrived = try await eventually { studio.thread?.messages.last?.text.contains("Start with") == true }; XCTAssertTrue(arrived)
        studio.stop()
        let reloaded = Studio(disk: disk, vault: vault, client: FixtureService())
        XCTAssertEqual(reloaded.thread?.messages.last?.state, .stopped)
        XCTAssertEqual(reloaded.thread?.messages.last?.note, "Stopped by you.")
        XCTAssertEqual(reloaded.thread?.messages.last?.text, "Start with the question you want to answer. ")
        XCTAssertEqual(reloaded.thread?.route.providerID, id)
        XCTAssertFalse(try String(contentsOf: disk.file, encoding: .utf8).contains("local-test-placeholder"))
    }
    func testModelSelectionInProvidersDoesNotRerouteOpenSharedDraft() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var p = Provider(name: "Fixture", base: "https://fixture.invalid/v1"); p.useManual("original")
        let route = ChatRoute(providerID: p.id, providerName: p.name, model: "original")
        let chat = ChatThread(sharedText: "Not yet sent", route: route)
        try disk.save(Library(providers: [p], chosen: p.id, threads: [chat], lastThread: chat.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        try studio.useModel("new-default", provider: p.id, manual: true, updateDraftRoute: false)
        XCTAssertEqual(studio.thread?.route, route)
        XCTAssertEqual(studio.provider(p.id)?.selected, "new-default")
    }

    func testFailedCatalogThenManualSelectionAndIsolatedReply() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let client = EffortRecorder(), studio = Studio(disk: disk, vault: MemoryVault(), client: client)
        let id = try studio.saveProvider(existing: nil, name: "Manual", base: "https://manual.example/v1", key: nil, manual: "", stream: true)
        let checked = try await eventually { !studio.scanning.contains(id) }; XCTAssertTrue(checked)
        XCTAssertTrue(studio.discoveryNotes[id]?.contains("manual") == true)
        try studio.useModel("lab/manual", provider: id, manual: true)
        studio.draft = "My private draft"
        let before = await client.requests; XCTAssertTrue(before.isEmpty)
        do { try await studio.checkSetupReply(provider: id, model: "stale/selection"); XCTFail("Stale confirmation") } catch {}
        try await studio.checkSetupReply(provider: id, model: "lab/manual")
        let after = await client.requests; XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after.first?.context, [Turn(role: .user, content: ProviderSetupDiagnostic.testPrompt)])
        XCTAssertEqual(after.first?.model, "lab/manual")
        XCTAssertTrue(studio.library.threads.isEmpty); XCTAssertEqual(studio.draft, "My private draft")
        studio.send()
        let finished = try await eventually { studio.working == nil }; XCTAssertTrue(finished)
        XCTAssertEqual(studio.thread?.route.model, "lab/manual"); XCTAssertEqual(studio.thread?.messages.last?.text, "OK")
    }

    func testProviderStopsPersistWithoutRetryOrIncludingPartialInFollowUp() async throws {
        for reason in [ReplyInterruption.length, .contentFilter] {
            let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
            defer { try? FileManager.default.removeItem(at: disk.folder) }
            var provider = Provider(name: "Fixture", base: "https://fixture.invalid/v1"); provider.useManual("lab/pinned")
            try disk.save(Library(providers: [provider], chosen: provider.id))
            let client = EffortRecorder(firstInterruption: reason), studio = Studio(disk: disk, vault: MemoryVault(), client: client)
            studio.draft = "Original question"; studio.send()
            let ended = try await eventually { studio.working == nil }; XCTAssertTrue(ended)
            let row = try XCTUnwrap(disk.read().threads.first?.messages.last)
            XCTAssertEqual(row.state, .stopped); XCTAssertEqual(row.text, "OK")
            XCTAssertEqual(row.interruption, reason); XCTAssertEqual(row.canContinueInDraft, reason == .length)
            let note = try XCTUnwrap(row.note)
            XCTAssertTrue(note.contains(reason == .length ? "length limit" : "content filter"))
            let first = await client.requests; XCTAssertEqual(first.count, 1)
            XCTAssertFalse(studio.includedHistory.contains { $0.id == row.id })
            studio.excludedTurnIDs = Set(studio.completeHistory.map(\.id)); studio.includeInstructions = false
            studio.draft = "New question"; studio.send()
            let followedUp = try await eventually { studio.working == nil }; XCTAssertTrue(followedUp)
            let sent = await client.requests
            XCTAssertEqual(sent.map(\.model), ["lab/pinned", "lab/pinned"])
            XCTAssertEqual(sent.last?.context, [Turn(role: .user, content: "New question")])
            XCTAssertEqual(studio.thread?.messages.last?.state, .complete); XCTAssertNil(studio.thread?.messages.last?.note)
        }
    }
    func testSimulatorKeychainRoundTripAndDelete() async throws {
        let vault = KeychainVault(service: "app.permuse.simulator-tests." + UUID().uuidString), id = UUID()
        defer { try? vault.remove(id) }
        try vault.set("fixture-value", for: id); XCTAssertEqual(try vault.get(id), "fixture-value")
        try vault.set("replacement", for: id); XCTAssertEqual(try vault.get(id), "replacement")
        try vault.remove(id); XCTAssertEqual(try vault.get(id), "")
    }

    func testSkillsMemoryAndPreviewAreEnforcedOnActualRequests() async throws {
        let disk = ShelfDisk(folder:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at:disk.folder) }
        var provider = Provider(name:"Test",base:"https://fixture.example/v1"); provider.useManual("fixture/chat")
        try disk.save(Library(providers:[provider],chosen:provider.id))
        let client = EffortRecorder(), studio = Studio(disk:disk,vault:MemoryVault(),client:client)
        let scope = AssistantSkillsScope(studio:studio), skill = AssistantSkill.builtIns[0]
        try studio.skills.selectSkill(skill.id,in:scope); try studio.skills.setMemoryEnabled(true,in:scope)
        try studio.skills.saveMemory(.init(projectID:nil,text:"Use metric units."),in:scope)
        let preview = studio.turnInstructions
        XCTAssertTrue(preview.contains(skill.instructions)); XCTAssertTrue(preview.contains("Use metric units."))
        studio.draft="Earlier private note"; studio.send()
        let finished = try await eventually {studio.working == nil}; XCTAssertTrue(finished)
        let first = await client.requests; XCTAssertEqual(first.last?.context.first,Turn(role:.system,content:preview))
        XCTAssertEqual(studio.turnInstructions,preview)
        studio.excludedTurnIDs = Set(studio.completeHistory.map(\.id)); studio.includeInstructions = false
        studio.draft="Send only this"; studio.send()
        let secondFinished = try await eventually {studio.working == nil}; XCTAssertTrue(secondFinished)
        let second = await client.requests; XCTAssertEqual(second.last?.context,[Turn(role:.user,content:"Send only this")])
        XCTAssertTrue(studio.excludedTurnIDs.isEmpty); XCTAssertTrue(studio.includeInstructions)
        let temp = studio.temporary(); temp.draft="A temporary question"; temp.send()
        let tempFinished = try await eventually {temp.working == nil}; XCTAssertTrue(tempFinished)
        let all = await client.requests; XCTAssertEqual(all.count,3); XCTAssertEqual(all.last?.context,[Turn(role:.user,content:"A temporary question")])
    }

    func testLocalWeatherIsSentOnlyWithUsablePermissionAndConditions() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let domain = UUID().uuidString, client = EffortRecorder()
        let preferences = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { preferences.removePersistentDomain(forName: domain) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1"); provider.useManual("fixture/chat")
        try disk.save(Library(providers: [provider], chosen: provider.id))
        var permission = CLAuthorizationStatus.authorizedWhenInUse, conditions: String? = "Cloudy, 18°C"
        var fixes = 0
        let resolver = LiveContextProvider(authorizationStatus: { permission }, isBackground: { false }, locationFetcher: {
            fixes += 1
            return .location(CLLocation(latitude: 43.65, longitude: -79.38))
        }, geocoder: { _ in "Toronto" }, weatherFetcher: { _, _ in conditions })
        let studio = Studio(disk: disk, vault: MemoryVault(), client: client, liveContext: resolver, preferences: preferences)
        let question = "What’s the weather?"
        func ask(_ room: Studio) async throws {
            room.draft = question; room.send()
            let done = try await eventually { room.working == nil }; XCTAssertTrue(done)
        }

        try await ask(studio)
        let initial = await client.requests
        XCTAssertEqual(initial.count, 1)
        XCTAssertEqual(initial.first?.context.last, Turn(role: .user, content: question))
        XCTAssertTrue(initial.first?.context.first?.content.contains("Cloudy, 18°C") == true)
        XCTAssertEqual(fixes, 1)
        XCTAssertFalse(studio.thread?.messages.contains { $0.text.contains("43.65") } ?? true)

        permission = .denied // A cached fix from the last turn must no longer be used.
        try await ask(studio)
        XCTAssertEqual(studio.thread?.messages.last?.state, .failed)
        XCTAssertTrue(studio.thread?.messages.last?.note?.contains("Settings") == true)
        permission = .authorizedWhenInUse; conditions = nil
        try await ask(studio)
        XCTAssertEqual(studio.thread?.messages.last?.note, LiveContextFailure.weatherUnavailable.localizedDescription)
        XCTAssertEqual(fixes, 2)
        let afterFailures = await client.requests; XCTAssertEqual(afterFailures.count, 1)

        studio.autoLocationEnabled = false
        let reopened = Studio(disk: disk, vault: MemoryVault(), client: client, liveContext: resolver, preferences: preferences)
        XCTAssertFalse(reopened.autoLocationEnabled)
        try await ask(reopened)
        let last = await client.requests
        XCTAssertEqual(last.count, 2)
        XCTAssertFalse(last.last?.context.contains { $0.role == .system } ?? true)
        XCTAssertEqual(fixes, 2)
        XCTAssertFalse(studio.temporary().autoLocationEnabled)
    }

    func testEffortFollowsTheChatAndIsCapturedAtSendTime() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let client = EffortRecorder(), studio = Studio(disk: disk, vault: MemoryVault(), client: client)
        let id = "gpt-6.2-sol"
        _ = try studio.saveProvider(existing: nil, name: "Lab", base: "https://fixture.example/v1", key: nil, manual: id, stream: true)
        XCTAssertNil(studio.reasoningEffort)
        studio.setEffort(.high)
        studio.draft = "First"; studio.send()
        let first = try XCTUnwrap(studio.thread?.id)
        studio.setEffort(.low) // Changes the next request, not the one in flight.
        let completed = try await eventually { studio.working == nil }; XCTAssertTrue(completed)
        let requests = await client.requests
        XCTAssertEqual(requests.map(\.model), [id]); XCTAssertEqual(requests.map(\.effort), [.high])
        let reloaded = Studio(disk: disk, vault: MemoryVault(), client: client)
        XCTAssertEqual(reloaded.reasoningEffort, .low)
        reloaded.newChat(); XCTAssertNil(reloaded.reasoningEffort)
        reloaded.setEffort(.medium); reloaded.open(first); XCTAssertEqual(reloaded.reasoningEffort, .low)
        reloaded.setEffort(nil); reloaded.draft = "Second"; reloaded.send()
        let second = try await eventually { reloaded.working == nil }; XCTAssertTrue(second)
        let final = await client.requests
        XCTAssertEqual(final.map(\.effort), [.high, nil])
        reloaded.newChat(); XCTAssertEqual(reloaded.reasoningEffort, .medium)
    }

    func testUnsentDraftSurvivesStudioReload() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Draft-Test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = ShelfDisk(folder: folder)
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("fixture/chat")
        try disk.save(Library(providers: [provider], chosen: provider.id))

        let first = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        first.draft = "Keep this before I close the app"
        first.checkpoint()

        let reopened = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        XCTAssertEqual(reopened.draft, "Keep this before I close the app")
    }

    func testUnsentAttachmentsSurviveStudioReload() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Attachment-Draft-Test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("fixture/vision")
        let disk = ShelfDisk(folder: folder)
        try disk.save(Library(providers: [provider], chosen: provider.id))
        let first = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        first.draft = "Keep these attachments"
        first.draftPhotos = [Data([1, 2, 3])]
        first.uploadDraft = UploadContent(name: "notes.txt", mime: "text/plain", data: Data([4, 5]))
        first.checkpoint()

        let reopened = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        XCTAssertEqual(reopened.draftPhotos, [Data([1, 2, 3])])
        XCTAssertEqual(reopened.uploadDraft?.data, Data([4, 5]))
    }

    func testSwitchingConversationAsksBeforeDiscardingDraft() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Draft-Switch-Test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("fixture/chat")
        let current = ChatThread(route: .init(providerID: provider.id, providerName: provider.name, model: "fixture/chat"))
        let other = ChatThread(route: current.route, title: "Another conversation")
        let disk = ShelfDisk(folder: folder)
        try disk.save(Library(providers: [provider], chosen: provider.id, threads: [current, other], lastThread: current.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draft = "Unsent work"
        studio.requestOpen(other.id)
        XCTAssertTrue(studio.showDraftSwitchConfirmation)
        XCTAssertEqual(studio.library.lastThread, current.id)
        studio.cancelDraftSwitch()
        XCTAssertFalse(studio.showDraftSwitchConfirmation)
        XCTAssertEqual(studio.library.lastThread, current.id)
        XCTAssertEqual(studio.draft, "Unsent work")
        studio.requestOpen(other.id)
        studio.resolveDraftSwitch(keepDraft: true)
        XCTAssertEqual(studio.library.lastThread, other.id)
        studio.open(current.id)
        XCTAssertEqual(studio.draft, "Unsent work")
    }

    func testSwitchingConversationSavesAttachmentsBeforeUpdatingTheCache() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let first = ChatThread(route: .init(providerID: UUID(), providerName: "Fixture", model: "chat"))
        let second = ChatThread(route: first.route)
        try disk.save(Library(threads: [first, second], lastThread: first.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draftPhotos = [Data([1])]
        studio.uploadDraft = UploadContent(name: "notes.txt", mime: "text/plain", data: Data([2]))
        studio.open(second.id)

        let reopened = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        reopened.open(first.id)
        XCTAssertEqual(reopened.draftPhotos, [Data([1])])
        XCTAssertEqual(reopened.uploadDraft?.data, Data([2]))
    }

    func testDiscardingDraftOnSwitchInvokesContinuationOnlyAfterSuccess() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let current = ChatThread(route: .init(providerID: UUID(), providerName: "Fixture", model: "chat"))
        let other = ChatThread(route: current.route)
        try disk.save(Library(threads: [current, other], lastThread: current.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draft = "Keep me until decision"
        var didNavigate = false

        studio.requestOpen(other.id) { didNavigate = true }
        XCTAssertFalse(didNavigate)
        XCTAssertTrue(studio.showDraftSwitchConfirmation)
        studio.cancelDraftSwitch()
        XCTAssertFalse(didNavigate)
        XCTAssertEqual(studio.library.lastThread, current.id)
        XCTAssertEqual(studio.draft, "Keep me until decision")

        studio.requestOpen(other.id) { didNavigate = true }
        studio.resolveDraftSwitch(keepDraft: false)
        XCTAssertTrue(didNavigate)
        XCTAssertEqual(studio.library.lastThread, other.id)
        XCTAssertEqual(studio.draft, "")
    }

    func testNewChatConfirmationRunsActionOnlyAfterSuccessfulSwitch() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let current = ChatThread(route: .init(providerID: UUID(), providerName: "Fixture", model: "chat"))
        try disk.save(Library(threads: [current], lastThread: current.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draft = "Stay or discard"
        var actionRan = false

        studio.requestNewChat { actionRan = true }
        XCTAssertFalse(actionRan)
        studio.cancelDraftSwitch()
        XCTAssertFalse(actionRan)
        XCTAssertEqual(studio.library.lastThread, current.id)

        studio.requestNewChat { actionRan = true }
        studio.resolveDraftSwitch(keepDraft: true)
        XCTAssertTrue(actionRan)
        XCTAssertNil(studio.library.lastThread)
        XCTAssertEqual(studio.draft, "")
    }

    func testRetryFailedFileReusesOriginalMetadataAndBytes() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("chat"); provider.fileParts = true
        let upload = try disk.storeUpload(.init(name: "original.txt", mime: "text/plain", data: Data([2, 4, 6])))
        let source = Entry(role: .user, text: "Read the original", upload: upload)
        let failed = Entry(role: .assistant, text: "", state: .failed)
        let thread = ChatThread(route: .init(providerID: provider.id, providerName: provider.name, model: "chat"), messages: [source, failed])
        try disk.save(Library(providers: [provider], threads: [thread], lastThread: thread.id))
        let client = EffortRecorder(), studio = Studio(disk: disk, vault: MemoryVault(), client: client)

        XCTAssertTrue(studio.retry(failed.id))
        let finished = try await eventually { studio.working == nil }
        XCTAssertTrue(finished)
        let requests = await client.requests
        XCTAssertEqual(requests.count, 1)
        let retried = try XCTUnwrap(requests.first?.context.last?.file)
        XCTAssertEqual(retried.name, "original.txt")
        XCTAssertEqual(retried.mime, "text/plain")
        XCTAssertEqual(retried.data, Data([2, 4, 6]))
        XCTAssertEqual(studio.thread?.messages.filter { $0.role == .user }.count, 1)
    }

    func testDiscardChangesOnlyTheSourceAndKeepsSharedSidecars() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let source = ChatThread(sharedText: "source", route: .init(providerID: UUID(), providerName: "Fixture", model: "chat"))
        let target = ChatThread(route: source.route)
        let photo = try disk.storeDraftImage(Data([1]))
        let upload = try disk.storeDraftUpload(.init(name: "note", mime: "text/plain", data: Data([2])))
        let a = source.id.uuidString, b = target.id.uuidString
        try disk.save(Library(threads: [source, target], lastThread: source.id,
                              draftText: [a: "source", b: "target", "new": "unrelated"],
                              draftPhotos: [a: [photo], b: [photo]], draftUploads: [a: upload, b: upload]))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        var callbacks = 0
        studio.requestOpen(target.id) {
            callbacks += 1
            XCTAssertEqual(studio.draft, "target")
            XCTAssertNil(studio.library.draftText?[a])
        }
        studio.resolveDraftSwitch(keepDraft: false)
        XCTAssertEqual(callbacks, 1)
        let saved = try disk.read()
        XCTAssertNil(saved.draftPhotos?[a]); XCTAssertNil(saved.draftUploads?[a])
        XCTAssertEqual(saved.draftText?["new"], "unrelated")
        XCTAssertEqual(saved.draftText?[b], "target")
        XCTAssertEqual(saved.draftPhotos?[b], [photo]); XCTAssertEqual(saved.draftUploads?[b], upload)
        XCTAssertEqual(try disk.draftImage(photo), Data([1])); XCTAssertEqual(try disk.draftUpload(upload).data, Data([2]))
        XCTAssertTrue(studio.open(source.id)); XCTAssertEqual(studio.draft, "")
    }

    func testRequestNewChatKeepsTypedDraftButOpensBlankWithOccupiedNewSlot() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let source = ChatThread(route: .init(providerID: UUID(), providerName: "Fixture", model: "chat"))
        try disk.save(Library(threads: [source], lastThread: source.id, draftText: ["new": "older draft"]))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draft = "new edits"
        studio.requestNewChat()
        studio.resolveDraftSwitch(keepDraft: true)
        XCTAssertEqual(studio.draft, ""); XCTAssertTrue(studio.draftPhotos.isEmpty); XCTAssertNil(studio.uploadDraft)
        let saved = try disk.read()
        XCTAssertEqual(saved.draftText?[source.id.uuidString], "new edits")
        XCTAssertTrue(saved.draftText?.values.contains("older draft") == true)
        XCTAssertTrue(studio.open(source.id)); XCTAssertEqual(studio.draft, "new edits")
    }

    func testStartingFreshFromNewComposerConfirmsOnceAndKeepsItsAttachments() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("chat")
        try disk.save(Library(providers: [provider], chosen: provider.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draft = "not sent"; studio.draftPhotos = [Data([3])]
        XCTAssertTrue(studio.newChat()) // Low-level navigation restores the current draft without prompting.
        XCTAssertEqual(studio.draft, "not sent"); XCTAssertFalse(studio.showDraftSwitchConfirmation)
        var opened = 0
        studio.requestNewChat { opened += 1 }
        XCTAssertEqual(opened, 0); XCTAssertTrue(studio.showDraftSwitchConfirmation)
        studio.resolveDraftSwitch(keepDraft: true)
        studio.resolveDraftSwitch(keepDraft: true)
        XCTAssertEqual(opened, 1); XCTAssertNil(studio.library.lastThread)
        XCTAssertEqual(studio.draft, ""); XCTAssertTrue(studio.draftPhotos.isEmpty)
        let reopened = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        let saved = try XCTUnwrap(reopened.visibleThreads.first)
        XCTAssertTrue(reopened.open(saved.id)); XCTAssertEqual(reopened.draft, "not sent")
        XCTAssertEqual(reopened.draftPhotos, [Data([3])])
    }

    func testFailedDiscardSwitchAndDeleteLeaveSourceAndSidecarsIntact() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let source = ChatThread(route: .init(providerID: UUID(), providerName: "Fixture", model: "chat"))
        let target = ChatThread(route: source.route)
        let photo = try disk.storeDraftImage(Data([3]))
        let upload = try disk.storeDraftUpload(.init(name: "note", mime: "text/plain", data: Data([4])))
        let a = source.id.uuidString
        try disk.save(Library(threads: [source, target], lastThread: source.id, draftText: [a: "saved"],
                              draftPhotos: [a: [photo]], draftUploads: [a: upload]))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draft = "not saved yet"
        try FileManager.default.removeItem(at: disk.file)
        try FileManager.default.createDirectory(at: disk.file, withIntermediateDirectories: true)
        studio.requestOpen(target.id) { XCTFail("A failed switch must not navigate") }
        studio.resolveDraftSwitch(keepDraft: false)
        studio.deleteThread(source.id)
        XCTAssertEqual(studio.library.lastThread, source.id); XCTAssertEqual(studio.draft, "not saved yet")
        XCTAssertEqual(studio.draftPhotos, [Data([3])]); XCTAssertEqual(studio.uploadDraft?.data, Data([4]))
        XCTAssertEqual(try disk.draftImage(photo), Data([3])); XCTAssertEqual(try disk.draftUpload(upload).data, Data([4]))
    }

    func testDeletingUnrelatedThreadDoesNotReplaceLiveNewChatText() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let other = ChatThread(route: .init(providerID: UUID(), providerName: "Fixture", model: "chat"))
        try disk.save(Library(threads: [other], draftText: ["new": "older text"]))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draft = "live edit"
        studio.deleteThread(other.id)
        XCTAssertEqual(studio.draft, "live edit")
        XCTAssertEqual(try disk.read().draftText?["new"], "live edit")
    }

    func testFailedDraftSaveKeepsPreviouslySavedAttachments() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draftPhotos = [Data([1])]
        studio.uploadDraft = UploadContent(name: "old.txt", mime: "text/plain", data: Data([2]))
        studio.checkpoint()
        let saved = try disk.read()
        let photo = try XCTUnwrap(saved.draftPhotos?["new"]?.first)
        let upload = try XCTUnwrap(saved.draftUploads?["new"])
        try FileManager.default.removeItem(at: disk.file)
        try FileManager.default.createDirectory(at: disk.file, withIntermediateDirectories: true)
        studio.draftPhotos = [Data([3])]
        studio.uploadDraft = UploadContent(name: "new.txt", mime: "text/plain", data: Data([4]))
        studio.checkpoint()

        XCTAssertEqual(try disk.draftImage(photo), Data([1]))
        XCTAssertEqual(try disk.draftUpload(upload).data, Data([2]))
        XCTAssertEqual(studio.draftPhotos, [Data([3])])
        XCTAssertNotNil(studio.notice)
    }

    func testTextAutosaveReusesDraftSidecarsAndDiscardRemovesThem() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let chat = ChatThread(route: .init(providerID: UUID(), providerName: "Fixture", model: "chat"))
        try disk.save(Library(threads: [chat], lastThread: chat.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draftPhotos = [Data([1])]
        studio.uploadDraft = UploadContent(name: "note.txt", mime: "text/plain", data: Data([2]))
        studio.checkpoint()
        let saved = try disk.read()
        let photo = try XCTUnwrap(saved.draftPhotos?[chat.id.uuidString]?.first)
        let upload = try XCTUnwrap(saved.draftUploads?[chat.id.uuidString])
        studio.draft = "An edited caption"
        studio.checkpoint()
        XCTAssertEqual(try disk.read().draftPhotos, saved.draftPhotos)
        XCTAssertEqual(try disk.read().draftUploads, saved.draftUploads)

        studio.requestNewChat()
        studio.resolveDraftSwitch(keepDraft: false)
        XCTAssertNil(try disk.read().draftPhotos?[chat.id.uuidString])
        XCTAssertNil(try disk.read().draftUploads?[chat.id.uuidString])
        XCTAssertFalse(disk.hasDraftImage(photo))
        XCTAssertFalse(disk.hasDraftUpload(upload))
    }

    func testLockedProjectDraftIsHiddenAndPreservedDuringOtherSaves() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let project = UUID()
        let hidden = ChatThread(project: project, route: .init(providerID: UUID(), providerName: "Fixture", model: "chat"))
        let photo = try disk.storeDraftImage(Data([9]))
        let upload = try disk.storeDraftUpload(.init(name: "private.txt", mime: "text/plain", data: Data([8])))
        let saved = Library(threads: [hidden], lastThread: hidden.id,
                            draftText: [hidden.id.uuidString: "Private draft"],
                            draftPhotos: [hidden.id.uuidString: [photo]],
                            draftUploads: [hidden.id.uuidString: upload])
        try disk.save(saved)
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService(), privacy: .init(protectedProjects: [project]))
        XCTAssertEqual(studio.draft, "")
        XCTAssertTrue(studio.draftPhotos.isEmpty)
        XCTAssertNil(studio.uploadDraft)
        studio.checkpoint()
        XCTAssertEqual(try disk.read().draftText, saved.draftText)
        XCTAssertEqual(try disk.read().draftPhotos, saved.draftPhotos)
        studio.open(nil)
        studio.draft = "Public draft"
        studio.checkpoint()
        XCTAssertEqual(try disk.read().draftText?[hidden.id.uuidString], "Private draft")
    }

    func testDeleteThreadAndRelockPreserveNewDraftAttachments() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let project = UUID()
        let route = ChatRoute(providerID: UUID(), providerName: "Fixture", model: "chat")
        let publicThread = ChatThread(route: route)
        let privateThread = ChatThread(project: project, route: route)
        let newPhoto = try disk.storeDraftImage(Data([5]))
        let newUpload = try disk.storeDraftUpload(.init(name: "new.txt", mime: "text/plain", data: Data([6])))
        let removedKey = publicThread.id.uuidString
        let removedPhoto = try disk.storeDraftImage(Data([7]))
        let removedUpload = try disk.storeDraftUpload(.init(name: "removed.txt", mime: "text/plain", data: Data([8])))
        try disk.save(Library(threads: [publicThread, privateThread], lastThread: publicThread.id,
                              draftText: ["new": "Unsent new draft", removedKey: "Delete me"],
                              draftPhotos: ["new": [newPhoto], removedKey: [removedPhoto]],
                              draftUploads: ["new": newUpload, removedKey: removedUpload]))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService(), privacy: .init(protectedProjects: [project]))
        studio.deleteThread(publicThread.id)
        XCTAssertEqual(studio.draft, "Unsent new draft")
        XCTAssertEqual(studio.draftPhotos, [Data([5])])
        XCTAssertEqual(studio.uploadDraft?.data, Data([6]))
        let afterDelete = try disk.read()
        XCTAssertNil(afterDelete.draftText?[removedKey])
        XCTAssertNil(afterDelete.draftPhotos?[removedKey])
        XCTAssertNil(afterDelete.draftUploads?[removedKey])
        XCTAssertFalse(disk.hasDraftImage(removedPhoto))
        XCTAssertFalse(disk.hasDraftUpload(removedUpload))

        let unlocked = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        unlocked.open(privateThread.id)
        let privateStudio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService(), privacy: .init(protectedProjects: [project]))
        XCTAssertEqual(privateStudio.draft, "")
        let saved = try disk.read()
        XCTAssertEqual(saved.draftText?["new"], "Unsent new draft")
        XCTAssertEqual(saved.draftPhotos?["new"], [newPhoto])
        XCTAssertEqual(saved.draftUploads?["new"], newUpload)
    }

    func testScrollPositionIsStoredPerConversation() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Scroll-Test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let anchor = Entry(role: .assistant, text: "Visible reply")
        var chat = ChatThread(route: .init(providerID: UUID(), providerName: "Fixture", model: "fixture/chat"), messages: [anchor])
        let disk = ShelfDisk(folder: folder)
        try disk.save(Library(threads: [chat], lastThread: chat.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.saveScrollPosition(anchor.id, in: chat.id)
        studio.checkpoint()
        let reopened = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        chat = try XCTUnwrap(reopened.library.threads.first)
        XCTAssertEqual(chat.scrollAnchor, anchor.id)
    }

    func testUnreadCountOnlyCountsCompleteAssistantEntriesAfterReadMarker() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Unread-Test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let firstReply = Entry(role: .assistant, text: "First", state: .complete)
        let secondReply = Entry(role: .assistant, text: "Second", state: .complete)
        let writing = Entry(role: .assistant, text: "", state: .writing)
        var chat = ChatThread(route: .init(providerID: UUID(), providerName: "Fixture", model: "fixture/chat"))
        chat.messages = [firstReply, secondReply, writing]
        chat.lastReadEntry = firstReply.id
        let disk = ShelfDisk(folder: folder)
        try disk.save(Library(threads: [chat], lastThread: chat.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        XCTAssertEqual(studio.unreadCount(in: chat.id), 1)
        studio.clearUnread(in: chat.id)
        XCTAssertEqual(studio.unreadCount(in: chat.id), 0)
    }

    func testRetryFailedRequestRestoresOriginalPromptAndDoesNotDuplicateIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Retry-Test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("fixture/chat")
        let user = Entry(role: .user, text: "Retry this exact prompt")
        let failure = Entry(role: .assistant, text: "", state: .failed, note: "You’re offline.")
        let chat = ChatThread(route: .init(providerID: provider.id, providerName: provider.name, model: "fixture/chat"), messages: [user, failure])
        let disk = ShelfDisk(folder: folder)
        try disk.save(Library(providers: [provider], chosen: provider.id, threads: [chat], lastThread: chat.id))
        let client = EffortRecorder()
        let studio = Studio(disk: disk, vault: MemoryVault(), client: client)

        XCTAssertTrue(studio.retry(failure.id))
        XCTAssertEqual(studio.draft, "")
        let finished = try await eventually { studio.working == nil }
        XCTAssertTrue(finished)
        let requests = await client.requests
        let request = try XCTUnwrap(requests.last)
        XCTAssertEqual(request.context.map(\.content), ["Retry this exact prompt"])
        XCTAssertFalse(studio.thread?.messages.contains(where: { $0.id == failure.id }) == true)
    }

    func testFavoriteModelsAreListedBeforeOtherModels() {
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.updateCatalog(["zeta", "alpha", "beta"])
        provider.favorites = ["zeta"]
        XCTAssertEqual(provider.models, ["zeta", "alpha", "beta"])
    }

    func testRetryKeepsAnUnrelatedDraftAndItsAttachments() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        var provider = Provider(name: "Fixture", base: "https://fixture.example/v1")
        provider.useManual("chat")
        let sourcePhoto = try disk.storeImage(Data([1]))
        let source = Entry(role: .user, text: "Original", photoIDs: [sourcePhoto])
        let failed = Entry(role: .assistant, text: "", state: .failed)
        let chat = ChatThread(route: .init(providerID: provider.id, providerName: provider.name, model: "chat"), messages: [source, failed])
        try disk.save(Library(providers: [provider], threads: [chat], lastThread: chat.id))
        let client = EffortRecorder()
        let studio = Studio(disk: disk, vault: MemoryVault(), client: client)
        studio.draft = "Unsent next question"
        studio.draftPhotos = [Data([2])]
        XCTAssertTrue(studio.persist())
        let savedPhoto = try XCTUnwrap(disk.read().draftPhotos?[chat.id.uuidString]?.first)
        XCTAssertTrue(studio.retry(failed.id))
        XCTAssertEqual(try disk.read().draftPhotos?[chat.id.uuidString], [savedPhoto])
        XCTAssertEqual(try disk.draftImage(savedPhoto), Data([2]))
        XCTAssertEqual(studio.draft, "Unsent next question")
        XCTAssertEqual(studio.draftPhotos, [Data([2])])
        let done = try await eventually { studio.working == nil }
        XCTAssertTrue(done)
        let requests = await client.requests
        XCTAssertEqual(requests.last?.context.last?.images, [Data([1])])
        XCTAssertEqual(studio.thread?.messages.filter { $0.role == .user }.count, 1)
        XCTAssertEqual(studio.thread?.messages.first?.id, source.id)
    }

    func testCompletionNotificationDefaultsToPrivateAndHonorsOptIn() throws {
        let suite = "Permuse-Notification-Test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let reply = Entry(role: .assistant, text: "Private response")
        let chat = ChatThread(route: .init(providerID: UUID(), providerName: "Fixture", model: "chat"), messages: [reply])
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService(), preferences: defaults)
        XCTAssertNil(studio.completionNotification(thread: chat, reply: reply))
        defaults.set(true, forKey: "notifications.replyCompletion")
        XCTAssertEqual(studio.completionNotification(thread: chat, reply: reply)?.content.body, "Your reply is ready to view.")
        defaults.set(false, forKey: "privacy.hideReplyTextInNotifications")
        XCTAssertEqual(studio.completionNotification(thread: chat, reply: reply)?.content.body, reply.text)
        defaults.set(true, forKey: "lockLibrary")
        XCTAssertEqual(studio.completionNotification(thread: chat, reply: reply)?.content.body, "Your reply is ready to view.")
        let temporary = Studio(disk: disk, vault: MemoryVault(), client: FixtureService(), temporary: Library(), preferences: defaults)
        XCTAssertNil(temporary.completionNotification(thread: chat, reply: reply))
    }
}

private actor EffortRecorder: PortalServing {
    let firstInterruption: ReplyInterruption?
    init(firstInterruption: ReplyInterruption? = nil) { self.firstInterruption = firstInterruption }
    struct Request: Sendable { let model: String; let effort: ReasoningEffort?; let context:[Turn] }
    private(set) var requests: [Request] = []
    func discover(base: URL, key: String) async throws -> [String] {
        if base.host == "manual.example" { throw PortalError.status(404) }
        return ["gpt-6.2-sol"]
    }
    func reply(base: URL, key: String, model: String, context: [Turn], stream: Bool, effort: ReasoningEffort?, requestUsage: Bool, receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        requests.append(Request(model: model, effort: effort,context:context)); await receive("OK")
        return ReplyInfo(interruption: requests.count == 1 ? firstInterruption : nil)
    }
}
