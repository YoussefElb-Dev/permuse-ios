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
}
