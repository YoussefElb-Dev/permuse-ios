import XCTest
@testable import PermuseCore
final class LibraryTests: XCTestCase {
    func testCatalogKeepsExplicitChoiceAndOtherProvidersAreIndependent() {
        var a = Provider(name: "North", base: "https://north.test/v1")
        var b = Provider(name: "South", base: "https://south.test/v1")
        a.useManual("lab/pinned"); b.updateCatalog(["south/only"]); a.updateCatalog(["north/one"])
        XCTAssertEqual(a.selected, "lab/pinned"); XCTAssertEqual(b.models,["south/only"])
        XCTAssertFalse(a.models.contains("south/only"))
    }
    func testRefreshRetiresVanishedDiscoveredSelection() {
        var p = Provider(name: "Desk", base: "https://desk.test")
        p.updateCatalog(["old"]); p.updateCatalog(["new"]); XCTAssertEqual(p.selected,"new")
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
