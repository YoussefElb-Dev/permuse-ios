import XCTest

final class LocalIntelligenceUITests: XCTestCase {
    func testExploreProvidesLocalToolsWithNoProvider() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest"]
        app.launch()
        let explore = app.buttons["tab-Explore"]
        XCTAssertTrue(explore.waitForExistence(timeout: 8))
        explore.tap()
        let local = app.descendants(matching: .any).matching(identifier: "explore-local-ai").firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 6))
        local.tap()
        let builder = app.buttons["AI Workflows"]
        XCTAssertTrue(builder.waitForExistence(timeout: 6))
        builder.tap()
        XCTAssertTrue(app.staticTexts["Research supplied notes"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Approve web search"].exists)
    }
}
