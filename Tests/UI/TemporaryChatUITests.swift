import XCTest

final class TemporaryChatUITests: XCTestCase {
    private func openTemporaryFromTools(_ app: XCUIApplication) {
        app.buttons["chat-tools"].tap()
        let startTemporary = app.buttons["tools-temporary-chat"]
        for _ in 0..<8 {
            if startTemporary.exists && startTemporary.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(startTemporary.isHittable)
        startTemporary.tap()
        XCTAssertTrue(app.navigationBars["Temporary chat"].waitForExistence(timeout: 5))
    }

    func testTemporaryRoomOffersPhotoAttachmentsAndShowsDraftPreview() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture", "-ChatPhotosFixture"]
        app.launch()
        openTemporaryFromTools(app)

        XCTAssertTrue(app.buttons["draft-photo-0"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["open-voice"].exists == false)
        XCTAssertTrue(app.buttons["chat-photo-menu"].exists)
        XCTAssertTrue(app.buttons["send"].isEnabled)
        app.buttons["send"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "message-photo-")).firstMatch.waitForExistence(timeout: 5))
    }

    func testImportButtonsAreDisabledOnceFourDraftPhotosArePresent() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture", "-ChatPhotosFixture"]
        app.launch()
        openTemporaryFromTools(app)

        XCTAssertTrue(app.buttons["draft-photo-3"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["chat-photo-menu"].isEnabled)
        XCTAssertTrue(app.buttons["send"].isEnabled)
    }

    func testClosingTemporaryRoomPreservesCurrentConversationAndDraft() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture"]
        app.launch()
        let composer = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        composer.tap(); composer.typeText("Ordinary conversation")
        app.buttons["send"].tap()
        XCTAssertTrue(app.buttons["Copy reply"].waitForExistence(timeout: 10))
        composer.tap(); composer.typeText("Unsent follow-up")

        openTemporaryFromTools(app)
        app.navigationBars["Temporary chat"].buttons["Close"].tap()
        let done = app.navigationBars["Chat tools"].buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5)); done.tap()
        let transcript = app.scrollViews["chat-transcript"]
        XCTAssertTrue(transcript.staticTexts["Ordinary conversation"].waitForExistence(timeout: 5))
        XCTAssertEqual(composer.value as? String, "Unsent follow-up")
    }
}
