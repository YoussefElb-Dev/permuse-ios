import Foundation
import XCTest
@testable import Permuse

final class DriveAccessTests: XCTestCase {
    private func scratch() throws -> URL {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        addTeardownBlock {try? FileManager.default.removeItem(at:root)}
        return root
    }
    func testNestedNameSearchReturnsOnlyItemsInSelectedFolder() throws {
        let root=try scratch(),sibling=try scratch();let dir=root.appendingPathComponent("Receipts",isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        try Data("needle".utf8).write(to:root.appendingPathComponent("Contents.txt"))
        try Data("local".utf8).write(to:dir.appendingPathComponent("Needle.txt"));try Data().write(to:sibling.appendingPathComponent("Needle-private.txt"))
        let before=try DriveAccess.list(root:root,at:[],matching:"")
        XCTAssertEqual(before.rows.map(\.name),["Receipts","Contents.txt"])
        let hits=try DriveAccess.list(root:root,at:[],matching:"NEEDLE")
        XCTAssertEqual(hits.rows.map(\.components),[["Receipts","Needle.txt"]]);XCTAssertFalse(hits.capped)
    }
    func testParentComponentsAndSymlinkCannotEscapeGrant() throws {
        let root=try scratch(),other=try scratch();let link=root.appendingPathComponent("outside")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:other)
        for parts in [[".."],["../a"],["x/y"],["outside"]] {XCTAssertThrowsError(try DriveAccess.descendant(root:root,parts:parts))}
        XCTAssertTrue(try DriveAccess.list(root:root,at:[],matching:"").rows.isEmpty)
    }
    @MainActor func testDisconnectRemovesOnlyBookmarkNotImportedFiles() throws {
        let disk=ShelfDisk(folder:try scratch()),studio=Studio(disk:disk,vault:MemoryVault(),client:FixtureService())
        let grant=DriveGrant(id:UUID(),label:"Personal",bookmark:Data([0,1,2]),project:nil)
        let original=disk.folder.appendingPathComponent("meeting.txt");try Data("Action items".utf8).write(to:original)
        let source=try DriveAccess.readPicked(original,folder:disk.folder,project:nil)
        try studio.changeDrive(grant);try studio.commitImportedCopy(source);try studio.changeDrive(grant,removing:true)
        XCTAssertTrue(studio.visibleDrives.isEmpty);XCTAssertTrue(try XCTUnwrap(disk.read().driveGrants).isEmpty)
        XCTAssertEqual(studio.bench.files.first?.pages,["Action items"])
        XCTAssertEqual(try Data(contentsOf:original),try Data(contentsOf:SourceImport.location(source,folder:disk.folder)))
    }
    @MainActor func testPersonalContextOnlyAppendsToDraftAndHonorsByteLimit() throws {
        let disk=ShelfDisk(folder:try scratch()),studio=Studio(disk:disk,vault:MemoryVault(),client:FixtureService())
        studio.draft="Plan my afternoon";try studio.appendDeviceText("  My next meeting: 3 pm\n")
        XCTAssertEqual(studio.draft,"Plan my afternoon\n\nMy next meeting: 3 pm");XCTAssertNil(studio.working);XCTAssertTrue(studio.library.threads.isEmpty)
        let before=studio.draft;XCTAssertThrowsError(try studio.appendDeviceText(String(repeating:"🍏",count:25_000)));XCTAssertEqual(studio.draft,before)
        XCTAssertFalse(FileManager.default.fileExists(atPath:disk.file.path))
    }
    @MainActor func testLockedProjectHidesDriveGrantAndBlocksChangingIt() throws {
        let project=UUID(),disk=ShelfDisk(folder:try scratch())
        let grant=DriveGrant(id:UUID(),label:"Private drive",bookmark:Data([1]),project:project)
        try disk.save(Library(driveGrants:[grant]));let studio=Studio(disk:disk,vault:MemoryVault(),client:FixtureService(),privacy:ProjectPrivacy(protectedProjects:[project]))
        XCTAssertTrue(studio.visibleDrives.isEmpty);XCTAssertThrowsError(try studio.changeDrive(grant,removing:true));XCTAssertEqual(try disk.read().driveGrants,[grant])
    }
}
