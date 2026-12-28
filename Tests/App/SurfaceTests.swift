import XCTest
@testable import Permuse

@MainActor final class SurfaceTests: XCTestCase {
    func testOnlyExactWidgetRoutesAreAccepted() {
        for action in WidgetRoute.allCases {
            XCTAssertEqual(WidgetRoute(url: action.url), action)
        }
        for bad in ["https://widget/voice", "permuse://widget/send", "permuse://widget/voice?start=1",
                    "permuse://widget/camera#x", "permuse://name@widget/recent", "permuse://widget/temporary/",
                    "permuse://widget/prompt?text=hello", "permuse://widget/%76oice"] {
            XCTAssertNil(WidgetRoute(url: URL(string: bad)!))
        }
    }

    func testMalformedTabOrderAndHiddenSelectionsRemainReachable() {
        let layout = TabLayout(order: "Images,Images,Unknown,Chat", hidden: "Chat,Images,Explore")
        XCTAssertEqual(layout.all, [.images, .chat, .explore, .library, .providers])
        XCTAssertEqual(layout.visible(selecting: .chat), [.chat, .library, .providers])
        XCTAssertEqual(layout.visible(selecting: .images), [.images, .chat, .library, .providers])
        XCTAssertEqual(TabLayout(order: "", hidden: "").all, Studio.Tab.destinations)
    }

    func testPaletteAndGlass() {
        XCTAssertEqual(WorkspaceTheme.oled.palette.canvas, 0)
        XCTAssertEqual(WorkspaceTheme.warm.scheme, .light)
        XCTAssertEqual(WorkspaceTheme.sepia.scheme, .light)
        XCTAssertEqual(WorkspaceTheme.graphite.scheme, .dark)
        XCTAssertEqual(WorkspaceAppearance.clamp(-1), 0)
        XCTAssertEqual(WorkspaceAppearance.clamp(5), 1)
        XCTAssertEqual(WorkspaceAppearance.clamp(.nan), 1)
    }

    func testLibraryReplyPreviewsRequirePermissionAndAnEligibleReply() {
        let route = ChatRoute(providerID: UUID(), providerName: "Test", model: "Test")
        var chat = ChatThread(route: route, messages: [Entry(role: .user, text: "Private prompt")])
        XCTAssertNil(ConversationSubtitle.excerpt(in: chat, permitted: true, protected: false))
        chat.messages.append(Entry(role: .assistant, text: "First\n  line", state: .writing))
        XCTAssertNil(ConversationSubtitle.excerpt(in: chat, permitted: true, protected: false))
        chat.messages[1].state = .complete
        XCTAssertNil(ConversationSubtitle.excerpt(in: chat, permitted: false, protected: false))
        XCTAssertNil(ConversationSubtitle.excerpt(in: chat, permitted: true, protected: true))
        XCTAssertEqual(ConversationSubtitle.excerpt(in: chat, permitted: true, protected: false), "First line")
        chat.expiresAt = .distantPast
        XCTAssertNil(ConversationSubtitle.excerpt(in: chat, permitted: true, protected: false))
    }

    func testCustomAccentRemainsVisibleWhenSwitchingThemes() {
        let dark = WorkspaceTheme.graphite.palette.raised
        let light = WorkspaceTheme.warm.palette.raised
        XCTAssertNotEqual(WorkspaceAppearance.readableAccent(0, on: dark, light: false), 0)
        XCTAssertNotEqual(WorkspaceAppearance.readableAccent(0xFFFFFF, on: light, light: true), 0xFFFFFF)
        XCTAssertEqual(WorkspaceAppearance.readableAccent(0xFFFFFF, on: dark, light: false), 0xFFFFFF)
        XCTAssertEqual(WorkspaceAppearance.readableAccent(0, on: light, light: true), 0)
    }

    func testEligibleFavoritesAndRecentsAreResolvedLocally() {
        let route = ChatRoute(providerID: UUID(), providerName: "Test", model: "Test")
        let project = UUID()
        var secret = ChatThread(route: route); secret.pinned = true; secret.project = project
        var pinned = ChatThread(route: route); pinned.pinned = true; pinned.updated = .distantPast
        let latest = ChatThread(route: route)
        let chats = [secret, pinned, latest]
        XCTAssertEqual(WidgetChats.list(chats, protected: [project], favorites: false).map(\.id), [latest.id, pinned.id])
        XCTAssertEqual(WidgetChats.list(chats, protected: [project], favorites: true).map(\.id), [pinned.id])
        XCTAssertEqual(WidgetChats.list([secret], protected: [project], favorites: true), [])
    }

    func testLivePayloadContainsOnlyFixedActivityKind() throws {
        let state = PermuseActivity.ContentState(kind: .reply)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: String])
        XCTAssertEqual(fields, ["kind": "reply"])
        XCTAssertNil(LiveStatus.kind(working: true, voice: true, image: true, blocked: true))
        XCTAssertEqual(LiveStatus.kind(working: true, voice: true, image: false, blocked: false), .voice)
        XCTAssertEqual(LiveStatus.kind(working: true, voice: false, image: false, blocked: false), .reply)
        XCTAssertEqual(LiveStatus.kind(working: false, voice: false, image: true, blocked: false), .image)
        XCTAssertNil(LiveStatus.kind(working: false, voice: false, image: false, blocked: false))
    }
}
