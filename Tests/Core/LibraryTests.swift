import XCTest
@testable import PermuseCore
final class LibraryTests: XCTestCase {
    func testRecoveryClearsReferencesToMissingProviderAndThread() {
        let provider = Provider(name: "Available", base: "https://available.test/v1")
        var library = Library(providers:[provider], chosen:UUID(), lastThread:UUID())
        library.recover()
        XCTAssertEqual(library.chosen, provider.id)
        XCTAssertNil(library.lastThread)
    }

    func testImageOnlyUserTurnSurvivesLibraryRoundTripAndEntersContext() throws {
        let image = ImageAttachment(data:Data([0xff,0xd8,0xff,0xd9]))
        var thread = ChatThread(route:.init(providerID:UUID(),providerName:"Vision",model:"vision/model"))
        thread.messages = [Entry(role:.user,text:"",images:[image])]
        let restored = try JSONDecoder().decode(ChatThread.self,from:JSONEncoder().encode(thread))
        XCTAssertEqual(restored,thread)
        XCTAssertEqual(restored.context,[Turn(role:.user,content:"",images:[image])])
    }
    func testCatalogKeepsExplicitChoiceAndOtherProvidersAreIndependent() {
        var a = Provider(name: "North", base: "https://north.test/v1")
        var b = Provider(name: "South", base: "https://south.test/v1")
        a.useManual("lab/pinned"); b.updateCatalog(["south/only"]); a.updateCatalog(["north/one"])
        XCTAssertEqual(a.selected, "lab/pinned"); XCTAssertEqual(b.models,["south/only"])
        XCTAssertFalse(a.models.contains("south/only"))
    }
    func testCatalogRefreshDoesNotChooseOrRetainMissingDiscoveredModels() {
        var fresh = Provider(name: "Desk", base: "https://desk.test")
        XCTAssertNil(fresh.selected)
        fresh.updateCatalog(["first"])
        XCTAssertNil(fresh.selected)

        var refreshed = Provider(name: "Desk", base: "https://desk.test")
        refreshed.updateCatalog(["old"])
        refreshed.selected = "old"
        let pinnedRoute = ChatRoute(providerID: refreshed.id, providerName: refreshed.name, model: "old")
        refreshed.updateCatalog(["new"])
        XCTAssertNil(refreshed.selected)
        XCTAssertEqual(pinnedRoute.model, "old")
    }

    func testManualModelRemainsSelectedAcrossCatalogRefresh() {
        var provider = Provider(name: "Desk", base: "https://desk.test")
        provider.useManual("lab/pinned")
        provider.updateCatalog(["new/discovered"])
        XCTAssertEqual(provider.selected, "lab/pinned")
        XCTAssertTrue(provider.models.contains("lab/pinned"))
    }

    func testLegacyV1EntryDecodesWithImageAndStateDefaults() throws {
        let fixture = #"{"id":"e27ef80f-7c34-4ed5-8af1-9dad07965c1f","role":"user","text":"A saved v1 prompt"}"#
        let entry = try JSONDecoder().decode(Entry.self, from: Data(fixture.utf8))
        XCTAssertEqual(entry.id, UUID(uuidString: "e27ef80f-7c34-4ed5-8af1-9dad07965c1f"))
        XCTAssertEqual(entry.role, .user)
        XCTAssertEqual(entry.text, "A saved v1 prompt")
        XCTAssertTrue(entry.images.isEmpty)
        XCTAssertEqual(entry.state, .complete)
        XCTAssertNil(entry.note)
    }
    func testInterruptedMessageRecoveryDoesNotDiscardPartialText() throws {
        let route = ChatRoute(providerID: UUID(), providerName: "Desk", model: "m")
        var t = ChatThread(route: route); t.messages = [Entry(role: .user,text:"Hi"), Entry(role:.assistant,text:"Par",state:.writing)]
        var lib = Library(); lib.threads = [t]
        let data = try JSONEncoder().encode(lib); var restored = try JSONDecoder().decode(Library.self,from:data); restored.recover()
        XCTAssertEqual(restored.threads[0].messages.last?.state,.stopped)
        XCTAssertEqual(restored.threads[0].messages.last?.text,"Par"); XCTAssertEqual(restored.threads[0].route,route)
    }
    func testRequestHistoryOmitsPartialOrEmptyAssistantEntries() {
        var t = ChatThread(route:.init(providerID:UUID(),providerName:"One",model:"m"))
        t.messages = [.init(role:.user,text:"A"), .init(role:.assistant,text:"partial",state:.stopped),.init(role:.user,text:"B"),.init(role:.assistant,text:"",state:.writing)]
        XCTAssertEqual(t.context.map(\.content),["A","B"])
    }
}
