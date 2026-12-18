import Foundation
import XCTest
@testable import PermuseCore

final class AIWorkflowTests: XCTestCase {
    func testOfflineChainUsesEditsAndNeverSearches() async throws {
        var run = try WorkflowRun(plan: .brief, input: "My source notes", title: "Report")
        let first = try await run.perform(generate: { _, input in
            XCTAssertEqual(input, "My source notes")
            return "Findings"
        }, approvedSearch: { _ in XCTFail("Unexpected search"); throw CancellationError() })
        XCTAssertEqual(run.current, .research)
        XCTAssertThrowsError(try run.accept(first, reviewed: " "))
        try run.accept(first, reviewed: "Verified findings")
        let second = try await run.perform(generate: { _, input in
            XCTAssertEqual(input, "Verified findings")
            return "Summary"
        })
        try run.accept(second, reviewed: second.text)
        let third = try await run.perform(generate: { instructions, input in
            XCTAssertTrue(instructions.contains("Spanish"))
            XCTAssertEqual(input, "Summary")
            return "Resumen"
        })
        try run.accept(third, reviewed: third.text)
        let document = try await run.perform(generate: { _, _ in XCTFail(); return "" })
        XCTAssertEqual(document.text, "# Report\n\nResumen")
        try run.accept(document, reviewed: document.text)
        XCTAssertNil(run.current)
        XCTAssertEqual(run.input, document.text)
    }

    func testSearchRequiresApprovalAndSourcesSurviveTranslation() async throws {
        let plan = AIWorkflow(steps: [.webSearch, .translate, .createDocument])
        var run = try WorkflowRun(plan: plan, input: " Question ", title: "Brief")
        do {
            _ = try await run.perform(generate: { _, _ in XCTFail(); return "" })
            XCTFail("Unapproved search")
        } catch { XCTAssertEqual(error as? WorkflowFailure, .consent) }
        let url = try XCTUnwrap(URL(string: "https://example.org/source"))
        let answer = try await run.perform(generate: { _, _ in XCTFail(); return "" }, approvedSearch: { query in
            XCTAssertEqual(query, "Question")
            return ResearchAnswer(text: "Research", sources: [.init(url: url, title: "Citation")])
        })
        try run.accept(answer, reviewed: "Edited evidence")
        let translated = try await run.perform(generate: { _, input in
            XCTAssertEqual(input, "Edited evidence")
            return "Evidencia"
        })
        try run.accept(translated, reviewed: translated.text)
        let document = try await run.perform(generate: { _, _ in XCTFail(); return "" })
        XCTAssertTrue(document.text.hasSuffix("<https://example.org/source>"))
        XCTAssertTrue(document.text.contains("Evidencia"))
    }

    func testRejectsAmbiguousOrUnsafeRecipesAndBlankInput() {
        for steps: [AIWorkflow.Step] in [[], [.ask, .ask], [.summarize, .webSearch], [.createDocument, .translate]] {
            XCTAssertThrowsError(try WorkflowRun(plan: AIWorkflow(steps: steps), input: "Notes", title: "Brief"))
        }
        XCTAssertThrowsError(try WorkflowRun(plan: .brief, input: " \n ", title: "Brief"))
        XCTAssertThrowsError(try WorkflowRun(plan: .brief, input: String(repeating: "💡", count: 4000), title: "Brief"))
    }

    func testModelFailureDoesNotAdvanceOrFallBack() async throws {
        let run = try WorkflowRun(plan: .brief, input: "Question", title: "Brief")
        do {
            _ = try await run.perform(generate: { _, _ in throw CancellationError() },
                                      approvedSearch: { _ in XCTFail(); throw CancellationError() })
            XCTFail()
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(run.current, .research)
    }
}
