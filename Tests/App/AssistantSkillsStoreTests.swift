import Foundation
import XCTest
@testable import Permuse

@MainActor final class AssistantSkillsStoreTests: XCTestCase {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func scope(_ thread: UUID? = nil, project: UUID? = nil, locked: Bool = false, temp: Bool = false) -> AssistantSkillsScope {
        .init(threadID: thread, projectID: project, isTemporary: temp, isLocked: locked)
    }

    private func turn(_ store: AssistantSkillsStore, _ scope: AssistantSkillsScope) -> String {
        store.turnInstructions(threadID: scope.threadID, projectID: scope.projectID, isTemporary: scope.isTemporary, isLocked: scope.isLocked)
    }

    func testFirstTurnCanUseDraftSkillWithoutPersistingItOrLeakingToOtherThreads() throws {
        let folder = try scratch(), store = AssistantSkillsStore(folder: folder)
        let skill = AssistantSkill.builtIns[0], draft = scope(), id = UUID()
        XCTAssertNil(store.loadError)
        try store.selectSkill(skill.id, in: draft)
        XCTAssertTrue(turn(store, draft).contains(skill.instructions))
        XCTAssertEqual(turn(store, scope(UUID())), "")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        try store.bindDraftSkill(to: id, projectID: nil, isTemporary: false, isLocked: false)
        XCTAssertEqual(turn(store, draft), "")
        let reopened = AssistantSkillsStore(folder: folder)
        XCTAssertEqual(reopened.selectedSkill(in: scope(id)), skill)
        try reopened.selectSkill(nil, in: scope(id))
        XCTAssertNil(AssistantSkillsStore(folder: folder).selectedSkill(in: scope(id)))
        try store.selectSkill(skill.id, in: draft); store.discardDraftSkill()
        XCTAssertEqual(turn(store, draft), "")
    }

    func testImportNeedsExplicitSaveAndDeletingCustomSkillClearsAllSelections() throws {
        let dir = try scratch(), folder = dir.appendingPathComponent("Library", isDirectory: true)
        let file = dir.appendingPathComponent("SKILL.md"), store = AssistantSkillsStore(folder: folder)
        try Data("---\nname: field-guide\ndescription: Reference\n---\n\nCite the source.".utf8).write(to: file)
        var skill = try AssistantSkillsFiles.importSkill(file)
        let one = scope(UUID()), two = scope(UUID(), project: UUID())
        XCTAssertFalse(store.skills(in: one).contains(skill))
        try store.saveSkill(skill, in: one)
        try store.selectSkill(skill.id, in: one); try store.selectSkill(skill.id, in: two)
        skill.instructions = "Cite two sources."; try store.saveSkill(skill, in: one)
        let reopened = AssistantSkillsStore(folder: folder)
        XCTAssertTrue(turn(reopened, two).contains(skill.instructions))
        XCTAssertThrowsError(try reopened.deleteSkill(AssistantSkill.builtIns[0].id, in: one))
        try reopened.deleteSkill(skill.id, in: one)
        let afterDelete = AssistantSkillsStore(folder: folder)
        XCTAssertNil(afterDelete.selectedSkill(in: one)); XCTAssertNil(afterDelete.selectedSkill(in: two))
        XCTAssertFalse(afterDelete.skills(in: one).contains(skill))
    }

    func testOptInGlobalAndProjectNotesCanBeEditedDisabledAndDeletedWhileOff() throws {
        let folder = try scratch(), store = AssistantSkillsStore(folder: folder)
        let project = UUID(), here = scope(UUID(), project: project), elsewhere = scope(UUID(), project: UUID())
        let global = AssistantMemory(projectID: nil, text: "Use metric units.")
        var local = AssistantMemory(projectID: project, text: "Use the working title Willow.")
        XCTAssertThrowsError(try store.saveMemory(global, in: here))
        try store.setMemoryEnabled(true, in: here)
        try store.saveMemory(global, in: here); try store.saveMemory(local, in: here)
        XCTAssertTrue(turn(store, here).contains(local.text)); XCTAssertTrue(turn(store, elsewhere).contains(global.text))
        XCTAssertEqual(store.memories(in: elsewhere), [global]); XCTAssertFalse(turn(store, elsewhere).contains(local.text))
        XCTAssertThrowsError(try store.deleteMemory(local.id, in: elsewhere))
        let widened = AssistantMemory(id: local.id, projectID: nil, text: "Changed scope")
        XCTAssertThrowsError(try store.saveMemory(widened, in: elsewhere))
        local.text = "Use the new project name."; local.enabled = false
        try store.saveMemory(local, in: here)
        XCTAssertFalse(turn(store, here).contains(local.text)); XCTAssertTrue(store.memories(in: here).contains(local))
        try store.setMemoryEnabled(false, in: here)
        let reopened = AssistantSkillsStore(folder: folder)
        XCTAssertFalse(reopened.usesMemory(in: here)); XCTAssertEqual(turn(reopened, here), "")
        local.enabled = true; try reopened.saveMemory(local, in: here)
        XCTAssertEqual(turn(reopened, here), "")
        try reopened.deleteMemory(local.id, in: here)
        try reopened.setMemoryEnabled(true, in: here)
        XCTAssertEqual(reopened.memories(in: here), [global])
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testHiddenProjectAndTemporaryStudioCannotInspectModifyOrSendStoredData() throws {
        let folder = try scratch(), project = UUID()
        let privateChat = ChatThread(project: project, route: .init(providerID: UUID(), providerName: "Test", model: "test"))
        let disk = ShelfDisk(folder: folder)
        try disk.save(Library(threads: [privateChat], lastThread: privateChat.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService(), privacy: ProjectPrivacy(protectedProjects: [project]))
        let store = AssistantSkillsStore(folder: folder.appendingPathComponent("Skills"))
        let unlocked = scope(privateChat.id, project: project), skill = AssistantSkill.builtIns[1]
        let note = AssistantMemory(projectID: project, text: "Private project fact")
        try store.selectSkill(skill.id, in: unlocked); try store.setMemoryEnabled(true, in: unlocked)
        try store.saveMemory(note, in: unlocked)
        XCTAssertNil(studio.thread)
        let locked = AssistantSkillsScope(studio: studio), temporary = AssistantSkillsScope(studio: studio.temporary())
        XCTAssertTrue(locked.isLocked); XCTAssertTrue(temporary.isTemporary)
        XCTAssertEqual(store.turnInstructions(for: studio), ""); XCTAssertEqual(store.turnInstructions(for: studio.temporary()), "")
        for blocked in [locked, temporary, scope(privateChat.id, project: project, locked: true), scope(privateChat.id, project: project, temp: true)] {
            XCTAssertEqual(turn(store, blocked), ""); XCTAssertNil(store.selectedSkill(in: blocked))
            XCTAssertTrue(store.skills(in: blocked).isEmpty); XCTAssertTrue(store.memories(in: blocked).isEmpty)
            XCTAssertThrowsError(try store.selectSkill(nil, in: blocked)); XCTAssertThrowsError(try store.setMemoryEnabled(false, in: blocked))
            XCTAssertThrowsError(try store.deleteMemory(note.id, in: blocked))
        }
        XCTAssertTrue(turn(store, unlocked).contains(note.text))
    }

    func testCorruptStateCannotBeOverwrittenAndReloadRecoversOnlyAfterRepair() throws {
        let folder = try scratch(), store = AssistantSkillsStore(folder: folder), chat = scope(UUID())
        try store.setMemoryEnabled(true, in: chat)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        let good = try Data(contentsOf: file), damaged = Data("{\"version\":1,".utf8)
        try damaged.write(to: file, options: .atomic)
        store.reload()
        XCTAssertNotNil(store.loadError); XCTAssertEqual(turn(store, chat), "")
        XCTAssertThrowsError(try store.saveMemory(.init(projectID: nil, text: "Should not overwrite"), in: chat))
        XCTAssertEqual(try Data(contentsOf: file), damaged)
        try good.write(to: file, options: .atomic); store.reload()
        XCTAssertNil(store.loadError); XCTAssertTrue(store.usesMemory(in: chat))
    }

    func testWriteFailureDoesNotPublishUnsavedState() throws {
        let root = try scratch(), folder = root.appendingPathComponent("Skills"), chat = scope(UUID())
        let store = AssistantSkillsStore(folder: folder)
        try store.setMemoryEnabled(true, in: chat)
        // Replace the destination with a directory: the atomic file replacement must fail.
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let sentinel = file.appendingPathComponent("keep")
        try Data([1]).write(to: sentinel)
        XCTAssertThrowsError(try store.saveMemory(.init(projectID: nil, text: "Unsaved"), in: chat))
        XCTAssertTrue(store.memories(in: chat).isEmpty)
        XCTAssertEqual(try Data(contentsOf: sentinel), Data([1]))
    }
}
