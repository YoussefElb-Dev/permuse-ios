import XCTest
@testable import PermuseCore

final class ChatControlsTests: XCTestCase {
    private let route = ChatRoute(providerID: UUID(), providerName: "Studio", model: "brief")

    func testRepeatedRegenerationPreservesOrderAndOnlySelectedAnswerEntersHistory() throws {
        var reply = Entry(role: .assistant, text: "First", model: "brief", elapsed: 1)
        let original = reply.id
        let scope = ReplyScope(omitted: [UUID()], instructions: false, condensed: false)
        reply.replyScope = scope
        for text in ["Second", "Third"] {
            reply.beginAlternative()
            XCTAssertEqual(reply.state, .writing)
            XCTAssertTrue(reply.text.isEmpty)
            reply.text = text
            reply.replyScope = nil
            reply.state = .complete
            reply.finishAlternative(success: true)
            reply.selectAlternative(0)
            XCTAssertEqual(reply.text, "First")
            XCTAssertEqual(reply.replyScope, scope)
            XCTAssertEqual(reply.elapsed, 1)
        }
        var restored = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(reply))
        for (index, expected) in ["First", "Second", "Third"].enumerated() {
            restored.selectAlternative(index)
            XCTAssertEqual(restored.id, original)
            XCTAssertEqual(restored.versions?.index, index)
            let thread = ChatThread(route: route, messages: [restored])
            XCTAssertEqual(thread.context.map(\.content), [expected])
            XCTAssertEqual(restored.versions?.others.count, 2)
        }
        restored.selectAlternative(-1)
        restored.selectAlternative(3)
        XCTAssertEqual(restored.text, "Third")
    }

    func testCrashDuringRegenerationRestoresOriginalAnswerAndQueue() throws {
        let original = Entry(role: .assistant, text: "Saved answer", model: "brief")
        var writing = original
        writing.beginAlternative()
        writing.text = "Incomplete"
        let queued = QueuedPrompt(text: "Next")
        let thread = ChatThread(followUps: [queued], route: route, messages: [writing])
        let bytes = try JSONEncoder().encode(Library(threads: [thread]))
        var restored = try JSONDecoder().decode(Library.self, from: bytes)
        restored.recover()
        let chat = try XCTUnwrap(restored.threads.first)
        XCTAssertEqual(chat.messages, [original])
        XCTAssertEqual(chat.followUps, [queued])
        let branch = try XCTUnwrap(chat.branch(through: original.id, to: route))
        XCTAssertNil(branch.followUps)
    }

    func testTightComposerGlyphsStayInsideSeparateTapTargets() {
        for count in 1...4 {
            let centers = (0..<count).map { index in
                CGFloat(index * 44 + 22) + ComposerShortcut.glyphShift(index: index, count: count)
            }
            XCTAssertEqual(centers[0] + centers[count - 1], CGFloat(44 * count))
            for index in 1..<count {
                XCTAssertEqual(centers[index] - centers[index - 1], count == 4 ? 40 : 38)
            }
        }
    }

    func testComposerShortcutOrderSkipsInvalidAndDuplicateValues() {
        XCTAssertEqual(ComposerShortcut.visible(ComposerShortcut.standard), [.photos, .effort, .voice])
        XCTAssertEqual(ComposerShortcut.visible("favorites,photos,old-action,photos"), [.favorites, .photos])
        XCTAssertTrue(ComposerShortcut.visible("").isEmpty)
    }
}
