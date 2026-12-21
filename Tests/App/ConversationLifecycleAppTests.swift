import Foundation
import XCTest
@testable import Permuse

final class ConversationLifecycleAppTests: XCTestCase {
    private let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    private let route = ChatRoute(providerID: UUID(), providerName: "Fixture", model: "chat")
    override func tearDown() {
        try? FileManager.default.removeItem(at: disk.folder)
        super.tearDown()
    }

    func testStorageDeduplicatesAndProtectsLockedReferences() throws {
        let photo = try disk.storeImage(Data([1, 2, 3]))
        let file = try disk.storeDraftUpload(.init(name: "memo", mime: "text/plain", data: Data([4, 5])))
        let row = Entry(role: .user, text: "secret", imageID: photo)
        let chat = ChatThread(route: route, messages: [row, Entry(role: .user, text: "", imageID: photo)])
        let project = UUID()
        let other = ChatThread(project: project, route: route, messages: [row])
        var lib = Library(threads: [chat, other], draftUploads: [chat.id.uuidString: file])
        try lib.shelve(chat.id, as: .trash, at: Date())
        try disk.save(lib)
        let item = try XCTUnwrap(lib.shelved?.first)
        let report = disk.storageReport(lib, protected: [project])
        XCTAssertEqual(report.logicalBytes, 5)
        XCTAssertEqual(report.reclaimableBytes, 2)
        disk.pruneImages(for: lib); disk.removeDraftUpload(file)
        XCTAssertEqual(try disk.draftUpload(file).data, Data([4, 5]))
        try lib.purgeConversation(chat.id)
        XCTAssertThrowsError(try disk.removePurgedFiles(item, keeping: lib))
        XCTAssertTrue(disk.hasDraftUpload(file))
        try disk.save(lib)
        try disk.removePurgedFiles(item, keeping: lib)
        XCTAssertFalse(disk.hasDraftUpload(file))
        XCTAssertEqual(try disk.image(photo), Data([1, 2, 3]))
    }

    @MainActor func testHiddenDraftRelaunchAndRestore() throws {
        let chat = ChatThread(route: route, title: "secret")
        try disk.save(Library(threads: [chat], lastThread: chat.id, draftText: ["new": "other draft"]))
        let studio = Studio(disk: disk)
        studio.draft = "live edit"; studio.draftPhotos = [Data([8])]
        XCTAssertTrue(studio.archiveConversation(chat.id))
        XCTAssertEqual(studio.draft, "other draft")
        studio.checkpoint()
        XCTAssertNil(try disk.read().draftPhotos?[chat.id.uuidString])
        XCTAssertTrue(studio.moveToRecentlyDeleted(chat.id, fromArchive: true))
        let next = Studio(disk: disk)
        XCTAssertTrue(next.visibleThreads.isEmpty)
        XCTAssertTrue(try BackupScope.capture(next.library, project: nil, privacy: ProjectPrivacy(), unlocked: [], disk: disk).threads.isEmpty)
        XCTAssertTrue(next.restoreShelved(chat.id))
        XCTAssertTrue(next.open(chat.id))
        XCTAssertEqual(next.draft, "live edit")
        XCTAssertEqual(next.draftPhotos, [Data([8])])
    }

    @MainActor func testExpiryNeverPurgesOrTouchesLockedProject() throws {
        let now = Date(), project = UUID()
        let chat = ChatThread(expiresAt: now, route: route)
        let secret = ChatThread(expiresAt: now, project: project, route: route)
        let keep = ChatThread(route: route)
        var lib = Library(threads: [chat, secret, keep])
        try lib.shelve(secret.id, as: .archive, at: now)
        try disk.save(lib)
        let studio = Studio(disk: disk, privacy: ProjectPrivacy(protectedProjects: [project]))
        studio.runConversationExpiry(now: now)
        studio.runConversationExpiry(now: .distantFuture)
        XCTAssertTrue(studio.visibleShelf(.archive).isEmpty)
        XCTAssertFalse(studio.restoreShelved(secret.id))
        XCTAssertFalse(studio.purgeDeleted(secret.id))
        XCTAssertEqual(studio.visibleShelf(.trash).map(\.id), [chat.id])
        XCTAssertEqual(studio.visibleThreads, [keep])
        XCTAssertTrue(studio.restoreShelved(chat.id))
        XCTAssertNil(studio.library.threads.last?.expiresAt)
    }

    @MainActor func testWriteFailureLeavesLiveDraftAndTranscript() throws {
        let chat = ChatThread(route: route)
        try disk.save(Library(threads: [chat], lastThread: chat.id))
        let studio = Studio(disk: disk)
        studio.draft = "still here"
        try FileManager.default.removeItem(at: disk.file)
        try FileManager.default.createDirectory(at: disk.file, withIntermediateDirectories: true)
        XCTAssertFalse(studio.moveToRecentlyDeleted(chat.id))
        XCTAssertEqual(studio.draft, "still here")
        XCTAssertEqual(studio.thread, chat)
    }

    func testRecoveryBlocksAllReclaimAndPruning() throws {
        let photo = try disk.storeImage(Data([6]))
        let chat = ChatThread(route: route, messages: [Entry(role: .user, text: "", imageID: photo)])
        var lib = Library(threads: [chat])
        try lib.shelve(chat.id, as: .trash, at: Date())
        try disk.save(lib)
        let item = try XCTUnwrap(lib.shelved?.first)
        try FileManager.default.createDirectory(at: disk.folder.appendingPathComponent("Recovery"), withIntermediateDirectories: true)
        XCTAssertEqual(disk.storageReport(lib, protected: []).reclaimableBytes, 0)
        try lib.purgeConversation(chat.id); try disk.save(lib)
        XCTAssertThrowsError(try disk.removePurgedFiles(item, keeping: lib))
        disk.pruneImages(for: lib)
        XCTAssertEqual(try disk.image(photo), Data([6]))
    }
}
