import XCTest

final class PermuseUITests: XCTestCase {
    private func app() -> XCUIApplication {
        let app = XCUIApplication(); app.launchArguments = ["-PermuseUITest"]; app.launch(); return app
    }
    func testEmptyWorkspaceOffersProviderConnection() {
        let app = app(); XCTAssertTrue(app.buttons["connectProvider"].waitForExistence(timeout:5))
        let field = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(screen.contains(field.frame)); XCTAssertTrue(field.isHittable)
        XCTAssertLessThan(screen.maxY - app.buttons["send"].frame.maxY, 55)
        XCTAssertFalse(app.buttons["tab-Providers"].exists)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); capture.name = "Permuse welcome"; capture.lifetime = .keepAlways; add(capture)
    }
    func testSidebarCanOpenLibraryAndReturnToChat() {
        let app = app(); app.buttons["sidebar"].tap()
        XCTAssertTrue(app.buttons["Close sidebar"].waitForExistence(timeout: 3))
        app.buttons["drawer-library"].tap()
        XCTAssertTrue(app.staticTexts["Conversations"].waitForExistence(timeout: 3))
        app.buttons["tab-Chat"].tap()
        XCTAssertTrue(app.buttons["connectProvider"].waitForExistence(timeout: 3))
    }
    func testProviderEditorShowsAccessibilityLabels() {
        let app = app(); app.buttons["connectProvider"].tap(); app.buttons["tab-Providers"].tap(); app.buttons["addCustom"].tap()
        XCTAssertTrue(app.textFields["name"].waitForExistence(timeout:3)); XCTAssertTrue(app.textFields["base"].exists); XCTAssertTrue(app.secureTextFields["apiKey"].exists); XCTAssertTrue(app.textFields["manualOnSave"].exists)
    }
    func testPresetDiscoveryChatAndReopen() {
        let app = app()
        app.buttons["connectProvider"].tap()
        let preset = app.buttons["addNIM"]
        XCTAssertTrue(preset.waitForExistence(timeout: 8)); preset.tap()
        XCTAssertEqual(app.textFields["base"].value as? String, "https://integrate.api.nvidia.com/v1")
        app.buttons["saveProvider"].tap()
        XCTAssertTrue(app.buttons["provider-NVIDIA NIM"].waitForExistence(timeout: 8))
        app.buttons["tab-Chat"].tap(); app.buttons["route"].tap()
        let search = app.textFields["searchModels"]
        XCTAssertTrue(search.waitForExistence(timeout: 8)); search.tap(); search.typeText("longform")
        let model = app.buttons["model-atelier/longform"]
        XCTAssertTrue(model.waitForExistence(timeout: 8)); model.tap()
        XCTAssertTrue(app.buttons["route"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["route"].label.contains("atelier/longform"))
        let composer = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        composer.tap(); composer.typeText("Release check"); app.buttons["send"].tap()
        let result = app.staticTexts.matching(NSPredicate(format:"label CONTAINS[c] %@", "change your mind")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Permuse fixture conversation"; shot.lifetime = .keepAlways; add(shot)
        app.terminate(); app.launchArguments = ["-PermuseUITest", "-KeepLibrary"]; app.launch()
        app.buttons["sidebar"].tap(); app.buttons["drawer-library"].tap()
        let row = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "thread-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8)); row.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 8)); XCTAssertTrue(app.buttons["route"].label.contains("atelier/longform"))
    }
}
