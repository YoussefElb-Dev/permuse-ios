import XCTest
@testable import PermuseCore

final class ConversationLifecycleTests: XCTestCase {
    private let route = ChatRoute(providerID: UUID(), providerName: "Fixture", model: "chat")

    func testArchiveRoundTripPreservesChildrenNotesAndDraft() throws {
        let entry = Entry(role: .user, text: "original", imageID: UUID())
        let chat = ChatThread(pinned: true, labels: ["home"], route: route, messages: [entry])
        let child = try XCTUnwrap(chat.branch(through: entry.id, to: route))
        let key = chat.id.uuidString
        let note = PrivateDraftNote(threadID: chat.id, projectID: nil, title: "note", text: "secret")
        let clip = Clip(thread: chat.id, entry: entry.id, text: "bookmark")
        let upload = StoredUpload(id: UUID(), name: "file", mime: "text/plain")
        let original = Library(privateNotes: [note], threads: [child, chat], workbench: Workbench(clips: [clip]),
                               draftText: [key: "later"], draftPhotos: [key: [UUID()]], draftUploads: [key: upload])
        var lib = original
        try lib.shelve(chat.id, as: .archive, at: Date())
        XCTAssertNil(lib.threads.first?.parent)
        XCTAssertNil(lib.threads.first?.forkEntry)
        XCTAssertNil(lib.draftText?[key]); XCTAssertNil(lib.draftPhotos?[key]); XCTAssertNil(lib.draftUploads?[key])
        XCTAssertTrue(lib.workbench?.clips.isEmpty == true); XCTAssertNil(lib.privateNotes)
        lib = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(lib))
        try lib.restoreConversation(chat.id)
        XCTAssertEqual(lib, original)
    }

    func testDeadlineBoundaryAndTrashRequiresExplicitPurge() throws {
        let date = Date(timeIntervalSince1970: 1000)
        var chat = ChatThread(route: route)
        XCTAssertFalse(chat.isExpired(at: date))
        chat.expiresAt = date
        XCTAssertFalse(chat.isExpired(at: date.addingTimeInterval(-1)))
        XCTAssertTrue(chat.isExpired(at: date))
        var lib = Library(threads: [chat])
        try lib.shelve(chat.id, as: .archive, at: date)
        XCTAssertThrowsError(try lib.purgeConversation(chat.id))
        try lib.trashArchive(chat.id, at: date)
        try lib.restoreConversation(chat.id)
        XCTAssertNil(lib.threads.first?.expiresAt)
        try lib.shelve(chat.id, as: .trash, at: date)
        try lib.purgeConversation(chat.id)
        XCTAssertNil(lib.shelved)
    }

    func testDraftConflictRefusesToOverwrite() throws {
        let chat = ChatThread(route: route)
        var lib = Library(threads: [chat], lastThread: chat.id)
        try lib.shelve(chat.id, as: .trash, at: Date())
        XCTAssertNil(lib.lastThread)
        lib.draftText = [chat.id.uuidString: "new"]
        let before = lib
        XCTAssertThrowsError(try lib.restoreConversation(chat.id))
        XCTAssertEqual(before, lib)
    }
}
