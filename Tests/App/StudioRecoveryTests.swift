import Foundation
import XCTest
@testable import Permuse

@MainActor final class StudioRecoveryTests: XCTestCase {
    func testCorruptionBlocksWritesUntilExplicitRecovery() throws {
        let disk = makeDisk()
        let original = Data("{broken-library".utf8)
        try write(original, to: disk)
        let studio = makeStudio(disk)

        XCTAssertTrue(studio.locked)
        XCTAssertTrue(studio.recoveryNeeded)
        studio.draft = "Keep the original"
        studio.persist()
        studio.checkpoint()
        studio.refreshStale()
        studio.send()
        XCTAssertFalse(studio.canSend)
        XCTAssertNil(studio.working)
        XCTAssertThrowsError(try studio.saveProvider(existing: nil, name: "Lab", base: "https://fixture.example/v1", key: nil, manual: "model", stream: true))
        studio.reload()

        XCTAssertTrue(studio.locked)
        XCTAssertTrue(studio.recoveryNeeded)
        XCTAssertEqual(try Data(contentsOf: disk.file), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recoveryFolder(disk).path))
    }

    func testExplicitRecoveryPreservesSidecarsAndEarlierCopies() throws {
        let disk = makeDisk()
        let original = Data("unreadable library".utf8)
        try write(original, to: disk)
        let sidecars = [
            UUID().uuidString + ".jpg",
            UUID().uuidString + ".upload",
            "Sources/" + UUID().uuidString + "/Original.pdf",
            "ImageStudio-v1/" + UUID().uuidString + "/Image.png",
            "AssistantSkills/AssistantSkills-v1.json",
            "Recovery/earlier-library.json"
        ].map { disk.folder.appendingPathComponent($0) }
        for url in sidecars {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(url.lastPathComponent.utf8).write(to: url)
        }
        let studio = makeStudio(disk)
        studio.draft = "Discarded draft"
        studio.excludedTurnIDs = [UUID()]
        let privacyEpoch = studio.privacyEpoch

        studio.recoverCorruptLibrary()

        XCTAssertFalse(studio.locked)
        XCTAssertFalse(studio.recoveryNeeded)
        XCTAssertEqual(studio.library, Library())
        XCTAssertEqual(try disk.read(), Library())
        XCTAssertEqual(studio.draft, "")
        XCTAssertTrue(studio.excludedTurnIDs.isEmpty)
        XCTAssertEqual(studio.privacyEpoch, privacyEpoch + 1)
        XCTAssertNotNil(studio.notice)
        let copies = try FileManager.default.contentsOfDirectory(at: recoveryFolder(disk), includingPropertiesForKeys: nil)
        let copy = try XCTUnwrap(copies.first { $0.lastPathComponent.hasPrefix("Library-v1-") })
        XCTAssertEqual(copies.count, 2)
        XCTAssertEqual(try Data(contentsOf: copy), original)
        XCTAssertTrue(try copy.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup ?? false)
        for url in sidecars {
            XCTAssertEqual(try Data(contentsOf: url), Data(url.lastPathComponent.utf8))
        }
        studio.checkpoint()
        studio.recoverCorruptLibrary()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(at: recoveryFolder(disk), includingPropertiesForKeys: nil).count, 2)
        for url in sidecars {
            XCTAssertEqual(try Data(contentsOf: url), Data(url.lastPathComponent.utf8))
        }
    }

    func testPreservationFailureKeepsOriginalAndRecoveryStateForRetry() throws {
        let disk = makeDisk()
        let original = Data("broken library".utf8)
        try write(original, to: disk)
        let blocker = Data("Recovery is a file".utf8)
        try blocker.write(to: recoveryFolder(disk))
        let studio = makeStudio(disk)

        studio.recoverCorruptLibrary()

        XCTAssertTrue(studio.locked)
        XCTAssertTrue(studio.recoveryNeeded)
        XCTAssertNotNil(studio.notice)
        XCTAssertEqual(try Data(contentsOf: disk.file), original)
        XCTAssertEqual(try Data(contentsOf: recoveryFolder(disk)), blocker)
        studio.checkpoint()
        XCTAssertEqual(try Data(contentsOf: disk.file), original)

        try FileManager.default.removeItem(at: recoveryFolder(disk))
        studio.recoverCorruptLibrary()
        XCTAssertFalse(studio.locked)
        XCTAssertFalse(studio.recoveryNeeded)
        XCTAssertEqual(try disk.read(), Library())
    }

    func testRecoveryRefusesLibraryThatBecameReadable() throws {
        let disk = makeDisk()
        try write(Data("broken library".utf8), to: disk)
        let studio = makeStudio(disk)
        let restored = Library(workbench: Workbench(desks: [Desk(name: "Restored", instructions: "Keep")]))
        try disk.save(restored)
        let original = try Data(contentsOf: disk.file)

        studio.recoverCorruptLibrary()

        XCTAssertTrue(studio.locked)
        XCTAssertTrue(studio.recoveryNeeded)
        XCTAssertEqual(try Data(contentsOf: disk.file), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recoveryFolder(disk).path))
        studio.reload()
        XCTAssertFalse(studio.locked)
        XCTAssertFalse(studio.recoveryNeeded)
        XCTAssertEqual(studio.library, restored)
        XCTAssertNil(studio.notice)
    }

    func testReloadRestoresSharedDraftThroughProjectPrivacy() throws {
        let disk = makeDisk()
        try write(Data("broken library".utf8), to: disk)
        let project = Desk(name: "Private", instructions: "")
        let route = ChatRoute(providerID: UUID(), providerName: "Lab", model: "model")
        let hidden = ChatThread(project: project.id, sharedText: "Private draft", route: route)
        let visible = ChatThread(sharedText: "Restored draft", route: route)
        let privacy = ProjectPrivacy(protectedProjects: [project.id])
        let privateStudio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService(), privacy: privacy)
        let publicStudio = makeStudio(disk)
        try disk.save(Library(threads: [visible], lastThread: visible.id))

        publicStudio.reload()

        XCTAssertFalse(publicStudio.locked)
        XCTAssertEqual(publicStudio.draft, "Restored draft")
        XCTAssertEqual(publicStudio.thread?.id, visible.id)
        try disk.save(Library(threads: [hidden], lastThread: hidden.id, workbench: Workbench(desks: [project])))
        privateStudio.reload()
        XCTAssertFalse(privateStudio.locked)
        XCTAssertFalse(privateStudio.recoveryNeeded)
        XCTAssertNil(privateStudio.thread)
        XCTAssertEqual(privateStudio.draft, "")
        XCTAssertTrue(privateStudio.visibleThreads.isEmpty)
        XCTAssertEqual(try disk.read().threads, [hidden])
    }

    func testReadFailureOffersRetryAndCanTransitionToCorruption() throws {
        let disk = makeDisk()
        try FileManager.default.createDirectory(at: disk.file, withIntermediateDirectories: true)
        let studio = makeStudio(disk)

        XCTAssertTrue(studio.locked)
        XCTAssertFalse(studio.recoveryNeeded)
        studio.recoverCorruptLibrary()
        studio.reload()
        XCTAssertTrue(studio.locked)
        XCTAssertFalse(studio.recoveryNeeded)
        XCTAssertNotNil(studio.notice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recoveryFolder(disk).path))

        try FileManager.default.removeItem(at: disk.file)
        try write(Data("broken library".utf8), to: disk)
        studio.reload()
        XCTAssertTrue(studio.locked)
        XCTAssertTrue(studio.recoveryNeeded)
        XCTAssertNil(studio.notice)

        try FileManager.default.removeItem(at: disk.file)
        try FileManager.default.createDirectory(at: disk.file, withIntermediateDirectories: true)
        studio.reload()
        XCTAssertTrue(studio.locked)
        XCTAssertFalse(studio.recoveryNeeded)
    }

    func testUnsupportedVersionRequiresExplicitRecovery() throws {
        let disk = makeDisk()
        var unsupported = Library()
        unsupported.version = 2
        let original = try JSONEncoder().encode(unsupported)
        try write(original, to: disk)
        let studio = makeStudio(disk)

        XCTAssertTrue(studio.locked)
        XCTAssertTrue(studio.recoveryNeeded)
        studio.checkpoint()
        XCTAssertEqual(try Data(contentsOf: disk.file), original)
        studio.recoverCorruptLibrary()
        XCTAssertFalse(studio.locked)
        XCTAssertFalse(studio.recoveryNeeded)
        XCTAssertEqual(try disk.read(), Library())
        let copy = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: recoveryFolder(disk), includingPropertiesForKeys: nil).first)
        XCTAssertEqual(try Data(contentsOf: copy), original)
    }

    func testTemporaryAndHealthyStudiosLeaveDiskAndDraftAlone() throws {
        let disk = makeDisk()
        try disk.save(Library())
        let studio = makeStudio(disk)
        let temporary = studio.temporary()
        let original = Data("became corrupt".utf8)
        try write(original, to: disk)
        studio.draft = "In-memory draft"
        temporary.draft = "Temporary draft"

        studio.reload()
        studio.recoverCorruptLibrary()
        temporary.reload()
        temporary.recoverCorruptLibrary()
        temporary.checkpoint()

        XCTAssertFalse(studio.locked)
        XCTAssertFalse(studio.recoveryNeeded)
        XCTAssertEqual(studio.draft, "In-memory draft")
        XCTAssertFalse(temporary.locked)
        XCTAssertFalse(temporary.recoveryNeeded)
        XCTAssertEqual(temporary.draft, "Temporary draft")
        XCTAssertEqual(try Data(contentsOf: disk.file), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recoveryFolder(disk).path))
    }

    private func makeDisk() -> ShelfDisk {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Studio-Recovery-\(UUID().uuidString)", isDirectory: true))
        addTeardownBlock { try? FileManager.default.removeItem(at: disk.folder) }
        return disk
    }

    private func makeStudio(_ disk: ShelfDisk) -> Studio {
        Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
    }

    private func recoveryFolder(_ disk: ShelfDisk) -> URL {
        disk.folder.appendingPathComponent("Recovery", isDirectory: true)
    }

    private func write(_ data: Data, to disk: ShelfDisk) throws {
        try FileManager.default.createDirectory(at: disk.folder, withIntermediateDirectories: true)
        try data.write(to: disk.file)
    }
}
