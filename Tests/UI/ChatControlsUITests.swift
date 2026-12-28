import XCTest

final class ChatControlsUITests: XCTestCase {
    private func launch(_ flags: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture"] + flags
        app.launch()
        XCTAssertTrue(app.textViews["composer"].waitForExistence(timeout: 6))
        return app
    }

    private func enter(_ text: String, in app: XCUIApplication) {
        let editor = app.textViews["composer"]
        editor.tap()
        editor.typeText(text)
    }

    func testUndoRetainsTextAndSendNowSkipsCountdown() {
        let app = launch(["-UndoSendFixture"])
        enter("Wait for me", in: app)
        app.buttons["send"].tap()
        app.buttons["undo-send"].tap()
        XCTAssertTrue(app.textViews["composer"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.textViews["composer"].value as? String, "Wait for me")
        XCTAssertFalse(app.scrollViews["chat-transcript"].exists)
        app.buttons["send"].tap()
        app.buttons["send-now"].tap()
        XCTAssertTrue(app.scrollViews["chat-transcript"].waitForExistence(timeout: 4))
    }

    func testCountdownCancelsWhenLeavingChatAndSendsOnlyAfterNewTap() {
        let app = launch(["-UndoSendFixture"])
        enter("Keep this draft", in: app)
        app.buttons["send"].tap()
        XCTAssertTrue(app.buttons["undo-send"].waitForExistence(timeout: 3))
        app.buttons["tab-Images"].tap()
        app.buttons["tab-Chat"].tap()
        XCTAssertTrue(app.textViews["composer"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.textViews["composer"].value as? String, "Keep this draft")
        XCTAssertFalse(app.scrollViews["chat-transcript"].exists)
        app.buttons["send"].tap()
        XCTAssertTrue(app.buttons["undo-send"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.scrollViews["chat-transcript"].waitForExistence(timeout: 9))
    }

    func testQueuedTextCanBeRecoveredAfterStoppingAReply() {
        let app = launch(["-HoldReplyFixture"])
        enter("Begin", in: app)
        app.buttons["send"].tap()
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 5))
        enter("Next question", in: app)
        app.buttons["enqueue"].tap()
        XCTAssertTrue(app.buttons["open-queue"].waitForExistence(timeout: 4))
        app.buttons["stop"].tap()
        app.buttons["Load next"].tap()
        XCTAssertEqual(app.textViews["composer"].value as? String, "Next question")
        XCTAssertFalse(app.buttons["open-queue"].exists)
    }

    func testRegenerateKeepsOnePromptAndTwoSelectableReplies() {
        let app = launch()
        enter("Try another version", in: app)
        app.buttons["send"].tap()
        XCTAssertTrue(app.buttons["regenerate"].waitForExistence(timeout: 8))
        app.buttons["regenerate"].tap()
        app.buttons["confirm-regenerate"].tap()
        XCTAssertTrue(app.buttons["Previous answer"].waitForExistence(timeout: 8))
        app.buttons["Previous answer"].tap()
        XCTAssertTrue(app.buttons["Next answer"].isEnabled)
        XCTAssertEqual(app.scrollViews["chat-transcript"].staticTexts.matching(identifier: "Try another version").count, 1)
    }

    func testEnableFavoriteShortcutAndSwitchNewChat() {
        let app = launch(["-FavoritesFixture"])
        app.buttons["chat-tools"].tap()
        app.buttons["customize-composer"].tap()
        app.buttons["Show Favorite models"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Done"].tap()
        app.buttons["quick-favorites"].tap()
        app.buttons["switch-favorite-gpt-6.2-sol"].tap()
        XCTAssertTrue(app.buttons["route"].label.contains("GPT 6.2 Sol"))
        XCTAssertFalse(app.scrollViews["chat-transcript"].exists)
    }
}
