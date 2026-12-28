import XCTest

final class ChatContextUITests: XCTestCase {
    func testComposerMeterOpensPreviewWithoutSendingOrRewritingTheDraft() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture"]
        app.launch()
        let editor = app.textViews["composer"]
        let meter = app.buttons["chat-context-meter"]
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        XCTAssertFalse(meter.exists)
        editor.tap()
        editor.typeText("Review this draft")
        XCTAssertTrue(meter.waitForExistence(timeout: 5))
        XCTAssertTrue(meter.isHittable)
        meter.tap()
        XCTAssertTrue(app.navigationBars["Send preview"].waitForExistence(timeout: 5))
        app.buttons["close-assistant-tool"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "Review this draft")
        XCTAssertFalse(app.buttons["stop"].exists)
    }
}
