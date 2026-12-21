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
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: app.navigationBars["Temporary chat"])
        let arrived = XCTWaiter.wait(for: [wait], timeout: 15)
        XCTAssertEqual(arrived, .completed)
    }

    func testTemporaryRoomOffersPhotoAttachmentsAndShowsDraftPreview() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture", "-ChatPhotosFixture"]
        app.launch()
        openTemporaryFromTools(app)
        let room = app.descendants(matching: .any)["temporary-room-content"]
        XCTAssertTrue(room.waitForExistence(timeout: 5))

        XCTAssertTrue(room.buttons["draft-photo-0"].waitForExistence(timeout: 3))
        XCTAssertTrue(room.buttons["open-voice"].exists == false)
        XCTAssertTrue(room.buttons["chat-photo-menu"].exists)
        XCTAssertTrue(room.buttons["send"].isEnabled)
        room.buttons["send"].tap()
        XCTAssertTrue(room.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "message-photo-")).firstMatch.waitForExistence(timeout: 5))
    }

    func testImportButtonsAreDisabledOnceFourDraftPhotosArePresent() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture", "-ChatPhotosFixture"]
        app.launch()
        openTemporaryFromTools(app)
        let room = app.descendants(matching: .any)["temporary-room-content"]
        XCTAssertTrue(room.waitForExistence(timeout: 5))

        XCTAssertTrue(room.buttons["draft-photo-3"].waitForExistence(timeout: 3))
        XCTAssertFalse(room.buttons["chat-photo-menu"].isEnabled)
        XCTAssertTrue(room.buttons["send"].isEnabled)
    }

    func testClosingTemporaryRoomPreservesCurrentConversationAndDraft() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture"]
        app.launch()
        let composer = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        composer.tap(); composer.typeText("Ordinary conversation")
        app.buttons["send"].tap()
        XCTAssertTrue(app.buttons["Copy reply"].waitForExistence(timeout: 20))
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
