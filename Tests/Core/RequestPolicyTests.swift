import XCTest
@testable import PermuseCore

final class RequestPolicyTests: XCTestCase {
    func testLocalOnlyStopsTransport() throws {
        let settings = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        try RequestPolicy.checkNetwork(settings)
        settings.set(true, forKey: RequestPolicy.localKey)
        XCTAssertThrowsError(try RequestPolicy.checkNetwork(settings))
    }
    func testSensitiveTextIsRemovedWithoutDamagingUnicode() {
        let input = "📫 a@example.org, password: abcdef and 123-45-6789"
        XCTAssertEqual(Shield.redact(input), "📫 [redacted], [redacted] and [redacted]")
        XCTAssertFalse(Shield.contains("no private details"))
        XCTAssertTrue(Shield.contains("+1 (514) 555-1234"))
    }
    func testContextPlanOnlyUsesIncludedOlderMessages() {
        let history = (0...9).map { Entry(role: $0.isMultiple(of: 2) ? .user : .assistant, text: "Turn \($0)") }
        let plan = ContextPlan(history: history, instructions: "", draft: "", window: 128, reserve: 64)
        XCTAssertEqual(plan.older.map(\.id), Array(history.prefix(4)).map(\.id))
        XCTAssertLessThanOrEqual(plan.remaining ?? 999, 64)
        XCTAssertFalse(plan.digest.contains("Turn 4"))
        XCTAssertNil(ContextPlan(history: [], instructions: "", draft: "", window: nil, reserve: 128).remaining)
    }
    func testTokenEstimatorDistinguishesScriptsAndModelFamilies() {
        let prose = "Write a clear summary of our Q4 launch plan with three action items."
        let cjk = "请帮我总结本季度的发布计划并列出三个行动项。"
        let code = "func sum(_ xs:[Int])->Int{xs.reduce(0,+)}"
        XCTAssertGreaterThan(TokenEstimator.count(cjk, model: "claude-3-5-sonnet"), TokenEstimator.count(prose, model: "claude-3-5-sonnet") / 2)
        XCTAssertGreaterThan(TokenEstimator.count(code, model: "gpt-4o"), code.count / 4)
        XCTAssertGreaterThanOrEqual(TokenEstimator.count(prose, model: "claude-3-5-sonnet"), TokenEstimator.count(prose, model: "gemini-2.5-pro"))
        let history = (0..<6).map { Entry(role: $0.isMultiple(of: 2) ? .user : .assistant, text: String(repeating: "alpha beta gamma ", count: 8)) }
        let over = ContextPlan(history: history, instructions: "", draft: "next", window: 140, reserve: 40, model: "gpt-4o")
        XCTAssertEqual(over.modelFamily, "GPT / o-series")
        XCTAssertLessThan(over.remaining ?? 0, 0)
        XCTAssertFalse(over.omittedWhenOverBudget.isEmpty)
        let roomy = ContextPlan(history: history, instructions: "", draft: "next", window: 4096, reserve: 256, model: "gpt-4o")
        XCTAssertTrue(roomy.omittedWhenOverBudget.isEmpty)
    }
}
