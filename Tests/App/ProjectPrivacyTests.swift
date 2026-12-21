import Foundation
import XCTest
@testable import Permuse

@MainActor final class ProjectPrivacyTests: XCTestCase {
    func testLockedProjectHidesSourcesChatsAndClipsWithoutChangingSavedHistory() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:folder)}
        let disk=ShelfDisk(folder:folder)
        let desk=Desk(name:"Private research",instructions:"Private instructions")
        let route=ChatRoute(providerID:UUID(),providerName:"Lab",model:"model")
        let privateEntry=Entry(role:.user,text:"Private message")
        let secret=ChatThread(project:desk.id,sharedText:"Private draft",route:route,messages:[privateEntry])
        let publicChat=ChatThread(route:route,messages:[Entry(role:.user,text:"Public question")])
        let file=SourceFile(name:"Private.pdf",project:desk.id,pages:["Secret"],kind:"PDF",detail:"")
        let clip=Clip(thread:secret.id,entry:privateEntry.id,text:"Private bookmark")
        let saved=Library(threads:[secret,publicChat],lastThread:secret.id,workbench:Workbench(desks:[desk],files:[file],clips:[clip]))
        try disk.save(saved)
        let privacy=ProjectPrivacy(protectedProjects:[desk.id])
        let studio=Studio(disk:disk,vault:MemoryVault(),client:FixtureService(),privacy:privacy)
        XCTAssertNil(studio.thread)
        XCTAssertEqual(studio.draft,"")
        XCTAssertEqual(studio.visibleThreads.map(\.id),[publicChat.id])
        XCTAssertTrue(studio.bench.files.isEmpty)
        XCTAssertTrue(studio.bench.clips.isEmpty)
        studio.open(secret.id)
        XCTAssertNil(studio.thread)
        studio.updateBench{$0.forms.append(.init(name:"Public template",body:"[subject]"))}
        studio.checkpoint()
        XCTAssertEqual(try disk.read().threads,saved.threads)
        XCTAssertEqual(try disk.read().workbench?.files,[file])
        XCTAssertThrowsError(try studio.commitSource(file))
        studio.open(publicChat.id)
        XCTAssertEqual(studio.thread?.id,publicChat.id)
        studio.draft="Public draft"
        studio.relockProjects()
        XCTAssertEqual(studio.draft,"Public draft")
        XCTAssertEqual(studio.thread?.id,publicChat.id)
    }
    func testGrantAppliesOnlyToTheSelectedProjectAndRevocationHidesItsData() {
        let protectedID=UUID(),otherID=UUID()
        let policy=ProjectPrivacy(protectedProjects:[protectedID,otherID])
        XCTAssertFalse(policy.allows(protectedID,unlockedProjects:[]))
        XCTAssertTrue(policy.allows(protectedID,unlockedProjects:[protectedID]))
        XCTAssertFalse(policy.allows(otherID,unlockedProjects:[protectedID]))
        XCTAssertTrue(policy.allows(nil,unlockedProjects:[]))
        XCTAssertFalse(policy.allows(protectedID,unlockedProjects:[]))
    }
}
