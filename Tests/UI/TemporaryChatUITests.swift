import XCTest

final class TemporaryChatUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func openTemporaryFromTools(_ app: XCUIApplication) {
        app.buttons["chat-tools"].tap()
        let startTemporary = app.buttons["tools-temporary-chat"]
        for _ in 0..<8 {
            if startTemporary.exists && startTemporary.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(startTemporary.isHittable)
        startTemporary.tap()
        // iOS 26 does not consistently expose a SwiftUI NavigationStack title as
        // the navigation bar's accessibility identifier during full-screen-cover
        // presentation. The room's own identifier is the stable, user-visible
        // presentation contract and is used by every test below.
        XCTAssertTrue(app.descendants(matching: .any)["temporary-room-content"].waitForExistence(timeout: 15))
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
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Temporary chat with four photos"
        capture.lifetime = .keepAlways
        add(capture)
        XCTAssertFalse(room.buttons["chat-photo-menu"].isEnabled)
        XCTAssertTrue(room.buttons["send"].isEnabled)
        room.buttons["remove-draft-photo-0"].tap()
        XCTAssertFalse(room.buttons["draft-photo-3"].exists)
        XCTAssertTrue(room.buttons["chat-photo-menu"].isEnabled)
        room.buttons["draft-photo-0"].tap()
        let preview = app.navigationBars["Photo preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.buttons["Done"].tap()
        XCTAssertTrue(room.buttons["draft-photo-0"].waitForExistence(timeout: 5))
        XCTAssertFalse(room.buttons["draft-photo-3"].exists)
        app.navigationBars["Temporary chat"].buttons["Close"].tap()
        let done = app.navigationBars["Chat tools"].buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(app.buttons["draft-photo-3"].waitForExistence(timeout: 5))
    }

    func testTemporaryRoomStartsEmptyEvenWhenTheParentHasFourPhotos() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture", "-ChatPhotosFixture", "-EmptyTemporaryDraft"]
        app.launch()
        XCTAssertTrue(app.buttons["draft-photo-3"].waitForExistence(timeout: 6))
        app.buttons["temporary-chat"].tap()
        let room = app.descendants(matching: .any)["temporary-room-content"]
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        XCTAssertFalse(room.buttons["draft-photo-0"].exists)
        XCTAssertFalse(room.buttons["send"].isEnabled)
        XCTAssertTrue(room.buttons["chat-photo-menu"].isEnabled)
        app.navigationBars["Temporary chat"].buttons["Close"].tap()
        XCTAssertTrue(app.buttons["draft-photo-3"].waitForExistence(timeout: 8))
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
