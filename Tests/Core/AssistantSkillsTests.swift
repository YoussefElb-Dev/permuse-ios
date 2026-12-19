import Foundation
import XCTest
@testable import PermuseCore

final class AssistantSkillsTests: XCTestCase {
    private func scope(_ thread: UUID? = nil, _ project: UUID? = nil, locked: Bool = false, temp: Bool = false) -> AssistantSkillsScope {
        .init(threadID: thread, projectID: project, isTemporary: temp, isLocked: locked)
    }

    func testSkillMarkdownRoundTripKeepsUnicodeQuotesAndParagraphsButNotIdentity() throws {
        let skill = AssistantSkill(name: "Café: \"édition\"", summary: "Revise a writer’s 'draft': 📝",
                                   instructions: "Read the [guide](./notes.md).\n\nKeep the author’s voice.")
        let exported = try AssistantSkillsMarkdown.export(skill)
        XCTAssertTrue(exported.hasPrefix("---\nname: cafe-edition\n"))
        let imported = try AssistantSkillsMarkdown.parse(Data(exported.utf8))
        XCTAssertNotEqual(imported.id, skill.id)
        XCTAssertEqual(imported.name, skill.name)
        XCTAssertEqual(imported.summary, skill.summary)
        XCTAssertEqual(imported.instructions, skill.instructions)
    }

    func testImportsFoldedDescriptionAndIgnoresExternalCapabilitiesAndNestedMetadata() throws {
        let file = ["\u{FEFF}---", "name: 'editor''s helper'", "description: >-", "  First line", "  and second line.",
                    "allowed-tools: Shell", "metadata:", "  name: nested", "  path: scripts/main.sh", "---", "", "Review the prose."].joined(separator: "\r\n")
        let skill = try AssistantSkillsMarkdown.parse(Data(file.utf8))
        XCTAssertEqual(skill.name, "editor's helper")
        XCTAssertEqual(skill.summary, "First line and second line.")
        XCTAssertEqual(skill.instructions, "Review the prose.")
        XCTAssertFalse(try AssistantSkillsMarkdown.export(skill).contains("scripts/main.sh"))
    }

    func testPlainTextImportAndMalformedOrOversizedFiles() throws {
        let markdown = try AssistantSkillsMarkdown.parse(Data("# Revision\n\nCheck the tone.".utf8))
        XCTAssertEqual(markdown.name, "Revision"); XCTAssertEqual(markdown.instructions, "Check the tone.")
        let plain = try AssistantSkillsMarkdown.parse(Data("Use examples.".utf8), filename: "Teaching.txt")
        XCTAssertEqual(plain.name, "Teaching"); XCTAssertEqual(plain.instructions, "Use examples.")
        for bad in ["---\nname: unclosed\nbody", "---\nname: A\nname: B\n---\nBody", "# Name only", "Bad\0text",
                    "---\ndescription: Missing name\n---\nBody", String(repeating: "🍊", count: 1537)] {
            XCTAssertThrowsError(try AssistantSkillsMarkdown.parse(Data(bad.utf8)))
        }
        XCTAssertThrowsError(try AssistantSkillsMarkdown.parse(Data([0xff, 0xfe])))
        XCTAssertThrowsError(try AssistantSkillsMarkdown.parse(Data(repeating: 65, count: AssistantSkillsMarkdown.maxBytes + 1)))
    }

    func testNewBuiltInsAreOptInAndRespectTemporaryScope() throws {
        let state = AssistantSkillsState()
        XCTAssertEqual(state.turnInstructions(in: scope()), "")
        for id in ["builtin.visual", "builtin.planner", "builtin.debug"] {
            let skill = try XCTUnwrap(state.skills.first { $0.id == id })
            XCTAssertEqual(try skill.normalized(), skill)
            let selection = AssistantSkillSelection(skillID: id, projectID: nil)
            XCTAssertTrue(state.turnInstructions(in: scope(), draft: selection).contains(skill.instructions))
            XCTAssertEqual(state.turnInstructions(in: scope(temp: true), draft: selection), "")
        }
    }

    func testThreadSelectionAndOptedInMemoriesHaveIndependentScopes() {
        let a = UUID(), b = UUID(), thread = UUID(), skill = AssistantSkill.builtIns[0]
        var state = AssistantSkillsState(selections: [thread: .init(skillID: skill.id, projectID: a)], memories: [
            .init(projectID: nil, text: "Global note"), .init(projectID: a, text: "Project A only"),
            .init(projectID: b, text: "Project B only"), .init(projectID: a, text: "Muted", enabled: false)])
        XCTAssertFalse(state.memoryEnabled)
        XCTAssertTrue(state.turnInstructions(in: scope(thread, a)).contains(skill.instructions))
        XCTAssertFalse(state.turnInstructions(in: scope(thread, a)).contains("Global note"))
        state.memoryEnabled = true
        let output = state.turnInstructions(in: scope(thread, a))
        XCTAssertTrue(output.contains("Project A only")); XCTAssertTrue(output.contains("Global note"))
        XCTAssertFalse(output.contains("Project B only")); XCTAssertFalse(output.contains("Muted"))
        XCTAssertFalse(state.turnInstructions(in: scope(UUID(), a)).contains(skill.instructions))
        XCTAssertFalse(state.turnInstructions(in: scope(thread, b)).contains(skill.instructions))
        XCTAssertFalse(state.turnInstructions(in: scope(nil)).contains("Project A only"))
        XCTAssertEqual(state.turnInstructions(in: scope(thread, a, locked: true)), "")
        XCTAssertEqual(state.turnInstructions(in: scope(thread, a, temp: true)), "")
    }

    func testUnboundDraftSkillNeverFallsBackIntoAnExistingConversation() {
        let skill = AssistantSkill.builtIns[1], state = AssistantSkillsState(), project = UUID()
        let draft = AssistantSkillSelection(skillID: skill.id, projectID: project)
        XCTAssertEqual(state.selectedSkill(in: scope(nil, project), draft: draft), skill)
        XCTAssertNil(state.selectedSkill(in: scope(UUID(), project), draft: draft))
        XCTAssertNil(state.selectedSkill(in: scope(nil, UUID()), draft: draft))
        XCTAssertNil(state.selectedSkill(in: scope(nil, project, temp: true), draft: draft))
    }

    func testByteBudgetKeepsWholeNotesAndPrioritizesProjectBeforeGlobal() throws {
        let project = UUID(), thread = UUID(), longNote = String(repeating: "🌿", count: 220)
        let skill = AssistantSkill(name: "Focus", summary: "Focus", instructions: String(repeating: "🔎", count: 1250))
        let state = AssistantSkillsState(customSkills: [skill], selections: [thread: .init(skillID: skill.id, projectID: project)],
                                        memoryEnabled: true, memories: [
            .init(projectID: nil, text: "G1:" + longNote), .init(projectID: nil, text: "G2:" + longNote),
            .init(projectID: project, text: "P1:" + longNote), .init(projectID: nil, text: "Short note"),
            .init(projectID: project, text: "P2:" + longNote)])
        try state.validate()
        let result = state.turnInstructions(in: scope(thread, project))
        XCTAssertLessThanOrEqual(result.utf8.count, 8192)
        XCTAssertTrue(result.contains(skill.instructions))
        for prefix in ["P1:", "P2:", "G1:"] { XCTAssertTrue(result.contains(prefix + longNote)) }
        XCTAssertFalse(result.contains("G2:")); XCTAssertTrue(result.hasSuffix("Short note"))
    }
}
