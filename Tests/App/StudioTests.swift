import XCTest
@testable import Permuse

@MainActor final class StudioTests: XCTestCase {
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
    func testNewProviderRequiresExplicitModelSelection() async throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        let id = try studio.saveProvider(existing: nil, name: "Catalog", base: "https://fixture.example/v1", key: nil, manual: "", stream: true)
        let found = try await eventually { !studio.scanning.contains(id) }
        XCTAssertTrue(found)
        XCTAssertEqual(studio.provider(id)?.models, ["atelier/brief", "atelier/longform"])
        XCTAssertNil(studio.provider(id)?.selected)
        studio.draft = "Hello"
        XCTAssertFalse(studio.canSend)
        try studio.useModel("atelier/brief", provider: id)
        XCTAssertEqual(studio.library.chosen, id)
        XCTAssertTrue(studio.canSend)
    }

    func testSimulatorKeychainRoundTripAndDelete() async throws {
        let vault = KeychainVault(service: "app.permuse.simulator-tests." + UUID().uuidString), id = UUID()
        defer { try? vault.remove(id) }
        try vault.set("fixture-value", for: id); XCTAssertEqual(try vault.get(id), "fixture-value")
        try vault.set("replacement", for: id); XCTAssertEqual(try vault.get(id), "replacement")
        try vault.remove(id); XCTAssertEqual(try vault.get(id), "")
    }
}
