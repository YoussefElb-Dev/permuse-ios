import XCTest

final class PermuseUITests: XCTestCase {
    private func app() -> XCUIApplication {
        let app = XCUIApplication(); app.launchArguments = ["-PermuseUITest"]; app.launch(); return app
    }
    func testEmptyWorkspaceOffersProviderConnection() {
        let app = app(); XCTAssertTrue(app.buttons["connectProvider"].waitForExistence(timeout:5)); XCTAssertTrue(app.tabBars.buttons["Providers"].exists)
    }
    func testProviderEditorShowsAccessibilityLabels() {
        let app = app(); app.buttons["connectProvider"].tap(); app.tabBars.buttons["Providers"].tap(); app.buttons["addCustom"].tap()
        XCTAssertTrue(app.textFields["name"].waitForExistence(timeout:3)); XCTAssertTrue(app.textFields["base"].exists); XCTAssertTrue(app.secureTextFields["apiKey"].exists); XCTAssertTrue(app.textFields["manualOnSave"].exists)
    }
}
