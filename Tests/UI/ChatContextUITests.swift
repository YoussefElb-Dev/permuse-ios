import XCTest

final class ChatContextUITests: XCTestCase {
    func testComposerMeterOpensPreviewWithoutSendingOrRewritingTheDraft() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture", "-ContextRingFixture"]
        app.launch()
        let editor = app.textViews["composer"]
        let meter = app.buttons["chat-context-meter"]
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        XCTAssertTrue(meter.waitForExistence(timeout: 5))
        let position = meter.frame
        XCTAssertGreaterThanOrEqual(position.width, 44)
        XCTAssertGreaterThanOrEqual(position.height, 44)
        XCTAssertGreaterThanOrEqual(position.minX, editor.frame.maxX - 1)
        XCTAssertLessThanOrEqual(position.maxY, app.buttons["send"].frame.minY + 1)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Composer context ring"
        capture.lifetime = .keepAlways
        add(capture)
        editor.tap()
        editor.typeText("Review this draft")
        let focused = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        focused.name = "Focused context meter"
        focused.lifetime = .keepAlways
        add(focused)
        XCTAssertEqual(meter.frame.midX, position.midX, accuracy: 1)
        XCTAssertGreaterThanOrEqual(meter.frame.minX, editor.frame.maxX - 1)
        XCTAssertTrue(meter.isHittable)
        XCTAssertTrue(meter.isEnabled)
        meter.tap()
        XCTAssertTrue(app.navigationBars["Send preview"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Context including reserve"].exists)
        XCTAssertTrue(app.staticTexts["Estimated text input"].exists)
        app.buttons["close-assistant-tool"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "Review this draft")
        XCTAssertFalse(app.buttons["stop"].exists)
    }
}
