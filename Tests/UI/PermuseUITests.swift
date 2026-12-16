import XCTest

final class PermuseUITests: XCTestCase {
    private func app(holdingReply:Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = holdingReply ? ["-PermuseUITest", "-HoldReply"] : ["-PermuseUITest"]
        app.launch()
        return app
    }
    func testEmptyWorkspaceOffersProviderConnection() {
        let app = app(); XCTAssertTrue(app.buttons["connectProvider"].waitForExistence(timeout:5)); XCTAssertTrue(app.tabBars.buttons["Providers"].exists)
    }
    func testProviderEditorShowsAccessibilityLabels() {
        let app = app(); app.buttons["connectProvider"].tap(); app.tabBars.buttons["Providers"].tap(); app.buttons["addCustom"].tap()
        XCTAssertTrue(app.textFields["name"].waitForExistence(timeout:3)); XCTAssertTrue(app.textFields["base"].exists); XCTAssertTrue(app.secureTextFields["apiKey"].exists); XCTAssertTrue(app.textFields["manualOnSave"].exists)
    }
    func testAttachmentMenuOffersPhotosAndFilesWithoutOpeningDeviceLibrary() {
        let app = app()
        let addPhoto = app.buttons["Add photo"]
        XCTAssertTrue(addPhoto.waitForExistence(timeout:5))
        addPhoto.tap()
        XCTAssertTrue(app.buttons["Choose from Photos"].waitForExistence(timeout:3))
        XCTAssertTrue(app.buttons["Choose from Files"].exists)
    }
    func testActiveReplyCanBeReopenedAndProviderModelIsExplicit() {
        let app = app(holdingReply:true)
        app.buttons["connectProvider"].tap()
        app.tabBars.buttons["Providers"].tap()
        app.buttons["addCustom"].tap()
        let name = app.textFields["name"]
        XCTAssertTrue(name.waitForExistence(timeout:5))
        name.tap(); name.typeText("Fixture provider")
        let base = app.textFields["base"]
        base.tap(); base.typeText("https://fixture.example/v1")
        app.buttons["saveProvider"].tap()
        XCTAssertTrue(app.buttons["provider-Fixture provider"].waitForExistence(timeout:5))

        app.tabBars.buttons["Chat"].tap()
        let route = app.buttons["route"]
        XCTAssertTrue(route.waitForExistence(timeout:5))
        let composer = app.descendants(matching:.any).matching(identifier:"composer").firstMatch
        composer.tap(); composer.typeText("Fixture active reply")
        XCTAssertTrue(route.label.contains("Choose model"))
        XCTAssertFalse(app.buttons["send"].isEnabled)
        route.tap()
        let modelChoice = app.buttons["model-atelier/brief"]
        XCTAssertTrue(modelChoice.waitForExistence(timeout:5))
        modelChoice.tap()
        XCTAssertTrue(route.label.contains("atelier/brief"))
        XCTAssertTrue(app.buttons["send"].isEnabled)
        app.buttons["send"].tap()
        app.buttons["newChat"].tap()
        let viewReply = app.buttons["View active reply"]
        XCTAssertTrue(viewReply.waitForExistence(timeout:5))
        viewReply.tap()
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout:5))
        XCTAssertTrue(route.label.contains("atelier/brief"))
        let partial = app.staticTexts.matching(NSPredicate(format:"label CONTAINS[c] %@", "Start with the question")).firstMatch
        XCTAssertTrue(partial.waitForExistence(timeout:5))
        app.buttons["stop"].tap()
    }
    func testPresetDiscoveryChatAndReopen() {
        let app = app()
        app.buttons["connectProvider"].tap()
        let preset = app.buttons["addNIM"]
        XCTAssertTrue(preset.waitForExistence(timeout: 8)); preset.tap()
        XCTAssertEqual(app.textFields["base"].value as? String, "https://integrate.api.nvidia.com/v1")
        app.buttons["saveProvider"].tap()
        XCTAssertTrue(app.buttons["provider-NVIDIA NIM"].waitForExistence(timeout: 8))
        app.tabBars.buttons["Chat"].tap(); app.buttons["route"].tap()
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
        app.tabBars.buttons["Library"].tap()
        let row = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "thread-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8)); row.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 8)); XCTAssertTrue(app.buttons["route"].label.contains("atelier/longform"))
    }
}
