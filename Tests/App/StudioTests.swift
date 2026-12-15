import XCTest
import CoreLocation
@testable import Permuse

@MainActor final class StudioTests: XCTestCase {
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
        XCTAssertEqual(reloaded.thread?.messages.last?.text, "Start with the question you want to answer. ")
        XCTAssertEqual(reloaded.thread?.route.providerID, id)
        XCTAssertFalse(try String(contentsOf: disk.file, encoding: .utf8).contains("local-test-placeholder"))
    }
    func testDiscoveryFailureLeavesExactManualModelUsable() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        let id = try studio.saveProvider(existing: nil, name: "Manual", base: "https://manual.example/v1", key: nil, manual: "lab/manual", stream: true)
        let checked = try await eventually { !studio.scanning.contains(id) }; XCTAssertTrue(checked)
        XCTAssertNotNil(studio.discoveryNotes[id]); XCTAssertEqual(studio.provider(id)?.selected, "lab/manual")
        studio.draft = "Hello"; XCTAssertTrue(studio.canSend)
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
}

private actor EffortRecorder: PortalServing {
    struct Request: Sendable { let model: String; let effort: ReasoningEffort?; let context:[Turn] }
    private(set) var requests: [Request] = []
    func discover(base: URL, key: String) async throws -> [String] { ["gpt-6.2-sol"] }
    func reply(base: URL, key: String, model: String, context: [Turn], stream: Bool, effort: ReasoningEffort?, requestUsage: Bool, receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        requests.append(Request(model: model, effort: effort,context:context)); await receive("OK"); return ReplyInfo()
    }
}
