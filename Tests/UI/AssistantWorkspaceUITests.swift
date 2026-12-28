import XCTest

final class AssistantWorkspaceUITests: XCTestCase {
    private func app() -> XCUIApplication {let a=XCUIApplication();a.launchArguments=["-PermuseUITest"];a.launch();return a}
    func testOfflineCommandWorksInAnUnconfiguredChat() {
        let a = app(), field = a.textViews["composer"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("/calc 6 * 7"); a.buttons["run-offline"].tap()
        XCTAssertTrue(a.staticTexts["42"].waitForExistence(timeout: 4))
        a.buttons["Use result"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        XCTAssertEqual(field.value as? String, "42")
        XCTAssertFalse(a.buttons["send"].isEnabled)
    }

    func testImageCommandSeedsPromptWithoutStartingPaidRequest() {
        let a=app(), composer=a.descendants(matching:.any).matching(identifier:"composer").firstMatch
        composer.tap();composer.typeText("/image A blue bicycle");a.buttons["run-command"].tap()
        let prompt=a.descendants(matching:.any).matching(identifier:"image-prompt").firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout:5));XCTAssertEqual(prompt.value as? String,"A blue bicycle")
        let connect = a.buttons["image-connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        XCTAssertFalse(a.buttons["image-submit"].exists)
        XCTAssertFalse(a.buttons["image-stop"].exists)
        let shot=XCTAttachment(screenshot:a.screenshot());shot.name="Permuse Images";shot.lifetime = .keepAlways;add(shot)
        connect.tap()
        XCTAssertTrue(a.buttons["addCustom"].waitForExistence(timeout: 5))
        a.buttons["tab-Images"].tap()
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertEqual(prompt.value as? String, "A blue bicycle")
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        XCTAssertFalse(a.buttons["image-submit"].exists)
        XCTAssertFalse(a.buttons["image-stop"].exists)
    }
    func testLocalPluginRunsAndAddsResultWithoutAProvider() {
        let a=app(), composer=a.descendants(matching:.any).matching(identifier:"composer").firstMatch
        composer.tap();composer.typeText("/plugins");a.buttons["run-command"].tap()
        let calc=a.buttons["Calculator"];XCTAssertTrue(calc.waitForExistence(timeout:6));calc.tap()
        a.buttons["Run on this iPhone"].tap();a.buttons["Add to draft"].tap();a.buttons["Done"].tap()
        if !a.buttons["close-assistant-tool"].isHittable {a.navigationBars.buttons.element(boundBy:0).tap()}
        a.buttons["close-assistant-tool"].tap();XCTAssertTrue(composer.waitForExistence(timeout:6));XCTAssertTrue((composer.value as? String)?.contains("16") == true)
        XCTAssertFalse(a.buttons["send"].isEnabled)
    }
}
