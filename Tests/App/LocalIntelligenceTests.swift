import Foundation
import XCTest
@testable import Permuse

final class LocalIntelligenceTests: XCTestCase {
    private func scratch() -> WorkflowStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return WorkflowStore(folder: dir)
    }

    func testReuseStoresOnlyRecipeNotRunOrPermission() throws {
        let store = scratch()
        var plan = AIWorkflow.brief
        plan.name = "Research brief"
        plan.steps[0] = .webSearch
        let run = try WorkflowRun(plan: plan, input: "Secret prompt", title: "Private title")
        try store.save(run.plan)
        let restored = try store.load()
        XCTAssertEqual(restored, [plan])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: store.file)) as? [[String: Any]])
        XCTAssertEqual(Set(try XCTUnwrap(json.first).keys), ["id", "name", "steps", "language"])
        plan.language = .french
        try store.save(plan)
        XCTAssertEqual(try store.load(), [plan])
        try store.delete(plan.id)
        XCTAssertTrue(try store.load().isEmpty)
    }

    func testDoesNotOverwriteCorruptOrInvalidRecipe() throws {
        let store = scratch()
        var plan = AIWorkflow.brief
        XCTAssertThrowsError(try store.save(plan))
        plan.name = "Brief"
        try store.save(plan)
        let unreadable = Data("broken".utf8)
        try unreadable.write(to: store.file)
        XCTAssertThrowsError(try store.save(plan))
        XCTAssertThrowsError(try store.delete(plan.id))
        XCTAssertEqual(try Data(contentsOf: store.file), unreadable)
    }

    func testUnavailableDeviceNeverFallsBack() async throws {
        guard let reason = OnDeviceIntelligence.unavailableReason else { throw XCTSkip("Model is ready on this device") }
        do {
            _ = try await OnDeviceIntelligence.generate(instructions: "Explain", input: "Rain")
            XCTFail("Unavailable model produced output")
        } catch { XCTAssertEqual(error.localizedDescription, reason) }
    }
}
