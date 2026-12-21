import XCTest
@testable import PermuseCore
final class LibraryTests: XCTestCase {
    func testDisplayNamesAreSearchableWithoutChangingCatalogIDs() {
        let ids = ["gpt-6.2-sol", "FogLare/gpt-6.2-sol", "openai/gpt-4o-mini", "local/DeepSeek-R1", "atelier/custom_model"]
        XCTAssertEqual(ids.map(ModelName.display), ["GPT 6.2 Sol", "GPT 6.2 Sol", "GPT 4o Mini", "DeepSeek R1", "Custom Model"])
        var p = Provider(name: "Catalog", base: "https://unit.test/v1")
        p.updateCatalog(ids)
        XCTAssertNil(p.selected)
        XCTAssertEqual(Set(p.models.filter { ModelName.matches($0, query: "gpt 6.2 sol") }), Set(ids.prefix(2)))
        XCTAssertEqual(p.models.filter { ModelName.matches($0, query: "foglare/gpt-6.2") }, [ids[1]])
    }
    func testCatalogKeepsExplicitChoiceAndOtherProvidersAreIndependent() {
        var a = Provider(name: "North", base: "https://north.test/v1")
        var b = Provider(name: "South", base: "https://south.test/v1")
        a.useManual("lab/pinned"); b.updateCatalog(["south/only"]); a.updateCatalog(["north/one"])
        XCTAssertEqual(a.selected, "lab/pinned"); XCTAssertEqual(b.models,["south/only"])
        XCTAssertFalse(a.models.contains("south/only"))
    }
    func testFavoriteModelsAppearFirstAndCanBeRemoved() {
        var provider = Provider(name: "Catalog", base: "https://unit.test/v1")
        provider.updateCatalog(["zeta", "alpha", "beta"])
        provider.toggleFavorite("zeta")
        XCTAssertEqual(provider.models, ["zeta", "alpha", "beta"])
        provider.toggleFavorite("zeta")
        XCTAssertEqual(provider.models, ["alpha", "beta", "zeta"])
    }
    func testMissingImageMetadataStaysUnknownForEachModel() {
        var provider = Provider(name: "Catalog", base: "https://unit.test/v1")
        provider.updateCatalog(["vision", "unknown"])
        provider.useManual("manual/model")
        provider.updateCatalog(ModelCatalog(models: ["vision", "unknown", "text-only"], capabilities: [
            "vision": ModelCapabilities(supportsImages: true, contextWindow: 8192),
            "text-only": ModelCapabilities(supportsImages: false)
        ]))

        XCTAssertEqual(provider.supportsImages("vision"), true)
        XCTAssertEqual(provider.supportsImages("text-only"), false)
        XCTAssertNil(provider.supportsImages("unknown"))
        XCTAssertNil(provider.supportsImages("manual/model"))
        XCTAssertNil(provider.supportsImages("absent"))
        XCTAssertEqual(provider.contextWindow("vision"), 8192)
        XCTAssertNil(provider.contextWindow("unknown"))
    }
    func testLegacyProviderDecodesWithoutFavoritesOrCapabilities() throws {
        let data = Data(#"{"id":"5FA138BC-CB50-4B6B-8A13-54166D4ECF06","name":"Legacy","base":"https://unit.test/v1","discovered":["legacy/model"],"manual":[],"selected":"legacy/model","stream":true}"#.utf8)
        let provider = try JSONDecoder().decode(Provider.self, from: data)

        XCTAssertNil(provider.favorites)
        XCTAssertNil(provider.supportsImages("legacy/model"))
        XCTAssertNil(provider.contextWindow("legacy/model"))
        XCTAssertEqual(provider.models, ["legacy/model"])
    }
    func testRefreshRetiresVanishedDiscoveredSelection() {
        var p = Provider(name: "Desk", base: "https://desk.test")
        p.updateCatalog(["old"]); p.selected = "old"; p.updateCatalog(["new"]); XCTAssertNil(p.selected)
    }
    func testOlderConversationWithoutEffortDecodesAsAuto() throws {
        let model = "Lab/gpt-6.2-sol"
        let saved = Data("""
        {"version":1,"providers":[],"threads":[{"id":"57E635FD-B83A-4AC1-B777-ADF598D7FB51","route":{"providerID":"5FA138BC-CB50-4B6B-8A13-54166D4ECF06","providerName":"Lab","model":"\(model)"},"title":"Existing chat","updated":0,"messages":[]}]}
        """.utf8)
        let library = try JSONDecoder().decode(Library.self, from: saved)
        let chat = try XCTUnwrap(library.threads.first)
        XCTAssertNil(chat.reasoningEffort); XCTAssertEqual(chat.route.model, model)
    }
    func testOldLibraryDecodesWithoutDraftsAndConversationMetadata() throws {
        let data = Data(#"{"version":1,"providers":[],"threads":[{"id":"57E635FD-B83A-4AC1-B777-ADF598D7FB51","route":{"providerID":"5FA138BC-CB50-4B6B-8A13-54166D4ECF06","providerName":"Lab","model":"m"},"title":"Existing chat","updated":0,"messages":[]}]}"#.utf8)
        let library = try JSONDecoder().decode(Library.self, from: data)
        let thread = try XCTUnwrap(library.threads.first)
        XCTAssertNil(thread.labels); XCTAssertNil(thread.scrollAnchor); XCTAssertNil(thread.lastReadEntry)
        XCTAssertNil(library.draftText)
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
