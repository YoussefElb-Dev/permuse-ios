import Foundation
import XCTest
@testable import Permuse

@MainActor final class PortableBackupTests: XCTestCase {
    func testConsentedFolderSettingsAreDeviceBoundEncryptedAndRevocable() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let vault = MemoryVault(), pass = "fixture passphrase"
        let store = BackupSettingsStore(disk: disk, vault: vault)
        XCTAssertNil(try store.load())
        let grant = DriveGrant(id: UUID(), label: "SECRET-LABEL", bookmark: Data("SECRET-BOOKMARK".utf8), project: nil)
        XCTAssertThrowsError(try BackupSettings(grant: grant, passphrase: "short", sync: true, protected: false))
        let settings = try BackupSettings(grant: grant, passphrase: pass, sync: true, protected: false)
        try store.save(settings)
        XCTAssertEqual(try store.load()?.grant, grant)
        let encrypted = try Data(contentsOf: store.file)
        for marker in [pass, grant.label, grant.bookmark.base64EncodedString()] {
            XCTAssertNil(encrypted.range(of: Data(marker.utf8)))
        }
        XCTAssertThrowsError(try BackupSettingsStore(disk: disk, vault: MemoryVault()).load())
        var tampered = encrypted; tampered[0] ^= 1
        try tampered.write(to: store.file, options: .completeFileProtection)
        XCTAssertThrowsError(try store.load())
        try store.disable()
        XCTAssertTrue(vault.values.isEmpty); XCTAssertNil(try store.load())
    }

    func testImmutableFolderSnapshotsRejectOverwriteCancelTraversalAndTampering() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let desk = Desk(name: "Hidden title", instructions: "Never in filenames")
        let library = Library(workbench: Workbench(desks: [desk]))
        try disk.save(library)
        let scope = try BackupScope.capture(library, project: desk.id, privacy: ProjectPrivacy(), unlocked: [], disk: disk)
        let pass = "fixture passphrase", root = disk.folder
        let file = try BackupFolder.prepare(scope, passphrase: pass, previous: nil, sync: true)
        let snapshot = try XCTUnwrap(file)
        XCTAssertNil(try BackupFolder.prepare(scope, passphrase: pass, previous: snapshot.digest, sync: true))
        let target = root.appendingPathComponent(snapshot.name)
        XCTAssertThrowsError(try BackupFolder.write(snapshot, root: root) { throw CancellationError() })
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        try BackupFolder.write(snapshot, root: root) { }
        XCTAssertFalse(snapshot.name.contains(desk.name))
        XCTAssertThrowsError(try BackupFolder.write(snapshot, root: root) { })
        let bytes = try Data(contentsOf: target)
        XCTAssertEqual(bytes, snapshot.bytes); XCTAssertNil(bytes.range(of: Data(desk.name.utf8)))
        XCTAssertEqual(try BackupFolder.pending(root: root, handled: []), [snapshot.name])
        XCTAssertTrue(try BackupFolder.pending(root: root, handled: [snapshot.name]).isEmpty)
        XCTAssertThrowsError(try BackupFolder.open("../" + snapshot.name, root: root, passphrase: pass))
        XCTAssertThrowsError(try BackupFolder.open(snapshot.name, root: root, passphrase: "wrong passphrase"))
        XCTAssertEqual(try BackupFolder.open(snapshot.name, root: root, passphrase: pass).project?.name, desk.name)
        var bad = bytes; bad[bytes.count - 1] ^= 1
        try bad.write(to: target)
        XCTAssertThrowsError(try BackupFolder.open(snapshot.name, root: root, passphrase: pass))
        XCTAssertEqual(try disk.read(), library)
    }

    func testAutomaticAuthorizationRejectsScopeOrPrivacyChangesAndUnsavedState() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let desk = Desk(name: "Selected", instructions: "")
        let library = Library(workbench: Workbench(desks: [desk]))
        try disk.save(library)
        let studio = Studio(disk: disk, privacy: ProjectPrivacy())
        let review = try studio.reviewBackup(project: desk.id)
        try studio.authorizeBackup(review, project: desk.id, protected: false)
        XCTAssertThrowsError(try studio.authorizeBackup(review, project: nil, protected: false))
        XCTAssertThrowsError(try studio.authorizeBackup(review, project: desk.id, protected: true))
        studio.draft = "Unsaved"
        XCTAssertThrowsError(try studio.authorizeBackup(review, project: desk.id, protected: false))
        let current = try studio.reviewBackup(project: desk.id)
        try disk.save(Library())
        XCTAssertThrowsError(try studio.authorizeBackup(current, project: desk.id, protected: false))
    }

    func testIncomingSnapshotRequiresLiveReviewAndKeepsBothVersions() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let route = ChatRoute(providerID: UUID(), providerName: "fixture", model: "m")
        var thread = ChatThread(route: route, title: "Local")
        let original = Library(threads: [thread]); try disk.save(original)
        let studio = Studio(disk: disk, privacy: ProjectPrivacy())
        thread.title = "Other device"
        let scope = try BackupScope.capture(Library(threads: [thread]), project: nil, privacy: ProjectPrivacy(), unlocked: [], disk: disk)
        let snapshot = try XCTUnwrap(BackupFolder.prepare(scope, passphrase: "fixture passphrase", previous: nil, sync: true))
        try BackupFolder.write(snapshot, root: disk.folder) { }
        let opened = try BackupFolder.open(snapshot.name, root: disk.folder, passphrase: "fixture passphrase")
        let review = try studio.reviewRestore(opened, destination: nil)
        XCTAssertEqual(review.conflictingThreads, 1)
        XCTAssertEqual(try disk.read(), original)
        XCTAssertThrowsError(try studio.restoreCopies(review, active: { false }))
        XCTAssertEqual(try disk.read(), original)
        try studio.restoreCopies(review, active: { true })
        XCTAssertEqual(try disk.read().threads.map(\.title), ["Local", "Other device"])
        XCTAssertThrowsError(try studio.restoreCopies(review, active: { true }))
    }

    func testProtectedScopeRoundTripAsCopies() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let source = Desk(name: "Private", instructions: "work"), target = Desk(name: "Destination", instructions: "")
        let route = ChatRoute(providerID: UUID(), providerName: "old provider", model: "model")
        let image = try disk.storeImage(Data([1, 2, 3]))
        let entry = Entry(role: .user, text: "hello", photoIDs: [image])
        let thread = ChatThread(project: source.id, route: route, messages: [entry])
        let child = try XCTUnwrap(thread.branch(through: entry.id, to: route))
        let library = Library(threads: [thread, child], workbench: Workbench(desks: [source, target]), draftText: [thread.id.uuidString: "draft"])
        let locks = ProjectPrivacy(protectedProjects: [source.id, target.id])
        XCTAssertThrowsError(try BackupScope.capture(library, project: source.id, privacy: locks, unlocked: [], disk: disk))
        let scope = try BackupScope.capture(library, project: source.id, privacy: locks, unlocked: [source.id], disk: disk)
        XCTAssertEqual(scope.blobs.count, 1)
        let encrypted = try BackupEnvelope.seal(JSONEncoder().encode(scope), passphrase: "fixture passphrase")
        let recovered = try BackupScope.open(encrypted, passphrase: "fixture passphrase")
        XCTAssertThrowsError(try recovered.plan(into: library, project: nil, privacy: locks, unlocked: []))
        XCTAssertThrowsError(try recovered.plan(into: library, project: target.id, privacy: locks, unlocked: []))
        let plan = try recovered.plan(into: library, project: target.id, privacy: locks, unlocked: [target.id])
        let second = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: second.folder) }
        try second.save(library)
        // The destination already owns the colliding conversations and their distinct local file.
        try Data([7]).write(to: second.folder.appendingPathComponent(image.uuidString + ".jpg"))
        try plan.commit(to: second, authorize: {})
        let restored = try second.read(), copies = Array(restored.threads.suffix(2))
        XCTAssertEqual(Array(restored.threads.prefix(2)), library.threads)
        XCTAssertEqual(copies.map(\.project), [target.id, target.id]); XCTAssertNotEqual(copies[0].id, thread.id)
        XCTAssertEqual(copies[1].parent, copies[0].id); XCTAssertEqual(copies[1].forkEntry, copies[0].messages.first?.id)
        XCTAssertNotEqual(copies[0].route.providerID, route.providerID)
        let copiedImage = try XCTUnwrap(copies[0].messages.first?.photoIDs.first)
        XCTAssertEqual(copies[1].messages.first?.photoIDs.first, copiedImage)
        XCTAssertEqual(try second.image(copiedImage), Data([1, 2, 3]))
        XCTAssertEqual(try second.image(image), Data([7]))
        XCTAssertEqual(restored.draftText?[copies[0].id.uuidString], "draft")
    }

    func testCancelledStagingAndStaleReviewPreserveExistingDisk() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let image = try disk.storeImage(Data([2, 3]))
        let t = ChatThread(route: .init(providerID: UUID(), providerName: "offline", model: "m"),
                           messages: [Entry(role: .user, text: "one", photoIDs: [image])])
        let original = Library(threads: [t]); try disk.save(original)
        let scope = try BackupScope.capture(original, project: nil, privacy: ProjectPrivacy(), unlocked: [], disk: disk)
        let plan = try scope.plan(into: original, project: nil, privacy: ProjectPrivacy(), unlocked: [])
        let before = try Data(contentsOf: disk.file)
        let names = try FileManager.default.contentsOfDirectory(atPath: disk.folder.path).sorted()
        var checks = 0
        XCTAssertThrowsError(try plan.commit(to: disk) {
            checks += 1
            if checks == 2 { throw CancellationError() }
        })
        XCTAssertEqual(checks, 2); XCTAssertEqual(try Data(contentsOf: disk.file), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: disk.folder.path).sorted(), names)
        var changed = original; changed.lastThread = t.id; try disk.save(changed)
        XCTAssertThrowsError(try plan.commit(to: disk, authorize: {}))
        XCTAssertEqual(try disk.read(), changed); XCTAssertEqual(try disk.image(image), Data([2, 3]))
    }

    func testFailClosedForMissingBlobDuplicateIDsUnsafeNamesAndVersions() throws {
        let ref = BackupScope.Ref(kind: .photo, id: UUID())
        let message = BackupScope.Message(id: UUID(), role: .user, text: "hello", state: .complete,
                                          photos: [ref.id], upload: nil, model: nil)
        let thread = BackupScope.Thread(id: UUID(), title: "t", model: "m", updated: Date(), instructions: nil,
                                        parent: nil, fork: nil, revision: nil, messages: [message], draft: nil, draftPhotos: [], draftUpload: nil)
        let blob = BackupScope.Blob(ref: ref, bytes: Data([1]))
        for malformed in [BackupScope(version: 2, project: nil, threads: [thread], blobs: [blob]),
                          BackupScope(version: 1, project: nil, threads: [thread, thread], blobs: [blob]),
                          BackupScope(version: 1, project: nil, threads: [thread], blobs: []),
                          BackupScope(version: 1, project: nil, threads: [thread], blobs: [blob, blob])] {
            XCTAssertThrowsError(try malformed.plan(into: Library(), project: nil, privacy: ProjectPrivacy(), unlocked: []))
        }
        let upload = StoredUpload(id: UUID(), name: "../outside", mime: "text/plain")
        let invalid = BackupScope.Thread(id: UUID(), title: "t", model: "m", updated: Date(), instructions: nil,
                                         parent: nil, fork: nil, revision: nil, messages: [], draft: nil, draftPhotos: [], draftUpload: upload)
        XCTAssertThrowsError(try BackupScope(version: 1, project: nil, threads: [invalid], blobs: [
            .init(ref: .init(kind: .draftFile, id: upload.id), bytes: Data([1]))]).validate())
    }

    func testPreviewExcludesOtherWorkspaceAndRefusesTemporaryLibrary() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let desk = Desk(name: "PRIVATE-MARKER", instructions: "")
        let route = ChatRoute(providerID: UUID(), providerName: "PROVIDER-MARKER", model: "m")
        let publicChat = ChatThread(route: route, title: "Included")
        let lib = Library(threads: [publicChat, ChatThread(project: desk.id, route: route, title: "PRIVATE-CHAT")],
                          workbench: Workbench(desks: [desk]), driveGrants: [DriveGrant(id: UUID(), label: "BOOKMARK-MARKER", bookmark: Data([7]), project: nil)],
                          draftText: ["new":"UNASSIGNED-MARKER"])
        try disk.save(lib)
        let studio = Studio(disk: disk, privacy: ProjectPrivacy(protectedProjects: [desk.id]))
        let preview = try studio.reviewBackup(project: nil)
        XCTAssertEqual(preview.scope.threads.map(\.title), ["Included"])
        let decoded = String(decoding: try JSONEncoder().encode(preview.scope), as: UTF8.self)
        for marker in ["PRIVATE-MARKER", "PRIVATE-CHAT", "BOOKMARK-MARKER", "PROVIDER-MARKER", "UNASSIGNED-MARKER"] {
            XCTAssertFalse(decoded.contains(marker))
        }
        XCTAssertThrowsError(try studio.reviewBackup(project: desk.id))
        XCTAssertThrowsError(try studio.temporary().reviewBackup(project: nil))
        studio.relockProjects()
        XCTAssertThrowsError(try studio.sealBackup(preview, passphrase: "fixture passphrase"))
    }

    func testPublishFailureLeavesOriginalAndRemovesNewSidecars() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let image = try disk.storeImage(Data([3]))
        let entry = Entry(role: .user, text: "fixture", photoIDs: [image])
        let t = ChatThread(route: .init(providerID: UUID(), providerName: "Offline", model: "m"), messages: [entry])
        let base = Library(threads: [t]); try disk.save(base)
        let original = try Data(contentsOf: disk.file)
        let scope = try BackupScope.capture(base, project: nil, privacy: ProjectPrivacy(), unlocked: [], disk: disk)
        let plan = try scope.plan(into: base, project: nil, privacy: ProjectPrivacy(), unlocked: [])
        let files = try FileManager.default.contentsOfDirectory(atPath: disk.folder.path).sorted()
        var enteredPublication = false
        XCTAssertThrowsError(try plan.commit(to: disk, authorize: {}, beforePublication: {
            enteredPublication = true; throw CocoaError(.fileWriteOutOfSpace)
        }))
        XCTAssertTrue(enteredPublication); XCTAssertEqual(try Data(contentsOf: disk.file), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: disk.folder.path).sorted(), files)
    }

    func testIndependentAESGCMFixtureAndAuthenticationFailures() throws {
        let bytes = try XCTUnwrap(Data(base64Encoded: "UE1CQUNLMDEHBwcHBwcHBwcHBwcHBwcHCQkJCQkJCQkJCQkJzZ6pJykrneHNFlF5KVPj3F3Oj7OcbX393AkEaNnROA=="))
        let pass = "fixture passphrase", plain = Data("fixture payload".utf8)
        XCTAssertEqual(try BackupEnvelope.open(bytes, passphrase: pass), plain)
        XCTAssertThrowsError(try BackupEnvelope.open(bytes, passphrase: "incorrect fixture"))
        for index in [0, 8, 24, 36, bytes.count - 1] {
            var changed = bytes; changed[index] ^= 1
            XCTAssertThrowsError(try BackupEnvelope.open(changed, passphrase: pass))
        }
        let a = try BackupEnvelope.seal(plain, passphrase: pass)
        let b = try BackupEnvelope.seal(plain, passphrase: pass)
        XCTAssertNotEqual(a.prefix(24), b.prefix(24))
        XCTAssertNotEqual(a[24..<36], b[24..<36])
        XCTAssertEqual(try BackupEnvelope.open(b, passphrase: pass), plain)
    }
}
