import XCTest

final class TemporaryChatUITests: XCTestCase {
    func testTemporaryRoomOffersPhotoAttachmentsAndShowsDraftPreview() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture", "-ChatPhotosFixture"]
        app.launch()
        app.buttons["chat-tools"].tap()
        let startTemporary = app.buttons["Start temporary chat"]
        for _ in 0..<8 {
            if startTemporary.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(startTemporary.waitForExistence(timeout: 3))
        startTemporary.tap()

        XCTAssertTrue(app.staticTexts["Temporary chat"].waitForExistence(timeout: 5))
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
        app.buttons["chat-tools"].tap()
        let startTemporary = app.buttons["Start temporary chat"]
        for _ in 0..<8 {
            if startTemporary.isHittable { break }
            app.swipeUp()
        }
        startTemporary.tap()

        XCTAssertTrue(app.buttons["draft-photo-3"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["chat-photo-menu"].isEnabled)
        XCTAssertTrue(app.buttons["send"].isEnabled)
    }
}
