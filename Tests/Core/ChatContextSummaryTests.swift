import XCTest
@testable import PermuseCore

final class ChatContextSummaryTests: XCTestCase {
    func testContextRingTracksInputAndReplyReserveWithoutGuessingUnknownLimits() {
        func plan(_ window: Int?) -> ContextPlan {
            ContextPlan(history: [], instructions: "", draft: "word", window: window, reserve: 15)
        }
        XCTAssertEqual(plan(80).fractionUsed, 0.25)
        XCTAssertEqual(plan(20).fractionUsed, 1)
        XCTAssertEqual(plan(10).fractionUsed, 1)
        XCTAssertEqual(plan(10).remaining, -10)
        XCTAssertNil(plan(nil).fractionUsed)
        XCTAssertNil(plan(0).fractionUsed)
    }

    func testBudgetIncludesInstructionsDraftAndReserveWithUnknownAndSmallWindows() {
        let history = [Entry(role: .user, text: "word"), Entry(role: .assistant, text: "word")]
        let plan = ContextPlan(history: history, instructions: "word", draft: "  word  ", window: 32, reserve: 16)
        XCTAssertEqual(plan.estimated, 20)
        XCTAssertEqual(plan.remaining, -4)
        XCTAssertNil(ContextPlan(history: history, instructions: "", draft: "", window: nil, reserve: 1024).remaining)
    }

    func testEditedRangeKeepsRecentQuestionsAndExtractsDecisionsBeyondFirstLine() {
        let entries = [
            Entry(role: .user, text: "Plan a workshop. Our budget is $134.50."),
            Entry(role: .assistant, text: "A tentative date is possible.\nWe agreed on 14 March."),
            Entry(role: .user, text: "Which slides do we need?"),
            Entry(role: .assistant, text: "Use the shared template.")
        ]
        let plan = ContextPlan(history: entries, instructions: "memory", draft: "private", window: nil, reserve: 256, keeping: 1)
        XCTAssertEqual(plan.older, Array(entries.prefix(2)))
        XCTAssertTrue(plan.digest.contains("Plan a workshop."))
        XCTAssertTrue(plan.digest.contains("$134.50"))
        XCTAssertTrue(plan.digest.contains("14 March"))
        XCTAssertFalse(plan.digest.contains("slides"))
        XCTAssertFalse(plan.digest.contains("memory"))
        XCTAssertFalse(plan.digest.contains("private"))
    }

    func testExtractionIsBoundedAndSkipsFailedAndSystemTurns() {
        let entries = [Entry(role: .system, text: "System only"),
                       Entry(role: .assistant, text: "Failed answer", state: .failed)] +
            (0..<120).map { Entry(role: .user, text: "Need to keep \($0). " + String(repeating: "🍁", count: 240)) }
        let digest = ChatContextSummary.excerpts(from: entries)
        XCTAssertLessThanOrEqual(digest.split(separator: "\n").count, 12)
        XCTAssertLessThanOrEqual(digest.utf8.count, 3200)
        XCTAssertTrue(digest.contains("Need to keep 0."))
        XCTAssertTrue(digest.contains("Need to keep 119."))
        XCTAssertFalse(digest.contains("Failed answer"))
        XCTAssertFalse(digest.contains("System only"))
    }

    func testMultibyteGoalSurvivesTruncationWithoutBrokenText() {
        let goal = String(repeating: "研究課題", count: 60)
        let summary = ChatContextSummary.excerpts(from: [Entry(role: .user, text: goal)])
        XCTAssertTrue(summary.contains("研究課題"))
        XCTAssertTrue(summary.hasSuffix("…"))
        XCTAssertFalse(summary.contains("�"))
        XCTAssertLessThanOrEqual(summary.utf8.count, goal.utf8.count / 2)
    }

    func testSummaryIsScopedToUnchangedOmittedSourceAndNeverCarriesAttachments() throws {
        let source = [Entry(role: .user, text: "Original", imageID: UUID())]
        var chat = ChatThread(route: .init(providerID: UUID(), providerName: "Local", model: "test"), messages: source)
        let summary = try XCTUnwrap(ChatContextSummary(threadID: chat.id, epoch: 3, source: source, text: "Reviewed"))
        XCTAssertEqual(summary.reference.role, .user)
        XCTAssertTrue(summary.reference.photoIDs.isEmpty)
        XCTAssertNil(summary.reference.upload)
        XCTAssertTrue(summary.applies(to: chat, epoch: 3, excluded: [source[0].id]))
        XCTAssertFalse(summary.applies(to: chat, epoch: 3, excluded: []))
        XCTAssertFalse(summary.applies(to: chat, epoch: 4, excluded: summary.sourceIDs))
        var copy = chat
        copy.id = UUID()
        XCTAssertFalse(summary.applies(to: copy, epoch: 3, excluded: summary.sourceIDs))
        chat.messages[0].text = "Revised"
        XCTAssertFalse(summary.applies(to: chat, epoch: 3, excluded: summary.sourceIDs))
        XCTAssertNil(ChatContextSummary(threadID: chat.id, epoch: 3, source: source, text: " \n "))
        XCTAssertNil(ChatContextSummary(threadID: chat.id, epoch: 3, source: source, text: String(repeating: "x", count: 16_001)))
    }
}
