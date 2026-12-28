import XCTest

final class ChatPhotoImportUITests: XCTestCase {
    private func app(photos: Bool = false, largeType: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture"]
        if photos { app.launchArguments.append("-ChatPhotosFixture") }
        if largeType { app.launchArguments.append("-FolioLargeType") }
        app.launch()
        return app
    }

    private func openImportTools(_ app: XCUIApplication) {
        app.buttons["chat-tools"].tap()
        let photos = app.buttons["attach-photos"]
        for _ in 0..<8 {
            if photos.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(photos.waitForExistence(timeout: 3))
    }

    func testPhotosAndFilesActionsRemainInChatTools() {
        let app = app()
        XCTAssertTrue(app.buttons["open-voice"].exists)
        openImportTools(app)
        XCTAssertTrue(app.buttons["attach-photos"].isEnabled)
        XCTAssertTrue(app.buttons["attach-photo-files"].isEnabled)
    }

    func testInlinePhotoMenuOffersLibraryAndFiles() {
        let app = app()
        let menu = app.buttons["chat-photo-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        XCTAssertTrue(menu.isEnabled)
        menu.tap()
        XCTAssertTrue(app.buttons["Photos"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Files"].exists)
    }

    func testCancellingInlinePhotoPickerPreservesComposerDraft() {
        let app = app()
        let composer = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 3))
        composer.tap()
        composer.typeText("Keep this draft")

        let menu = app.buttons["chat-photo-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        menu.tap()
        let photos = app.buttons["Photos"]
        XCTAssertTrue(photos.waitForExistence(timeout: 3))
        photos.tap()

        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        XCTAssertEqual(composer.value as? String, "Keep this draft")
    }

    func testCancellingFilesPickerDoesNotPresentAnError() {
        let app = app()
        openImportTools(app)
        app.buttons["attach-photo-files"].tap()
        let cancel = app.buttons["Cancel"]
        guard cancel.waitForExistence(timeout: 30) else {
            return XCTFail("The Files picker did not present its Cancel button")
        }
        cancel.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: cancel)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        XCTAssertFalse(app.alerts["Photo import"].exists)
    }

    func testFourPhotoDraftCanPreviewAndRemoveWithoutStartingVoice() {
        let app = app(photos: true)
        XCTAssertTrue(app.buttons["draft-photo-0"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["open-voice"].exists)
        app.buttons["draft-photo-0"].tap()
        XCTAssertTrue(app.navigationBars["Photo preview"].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        for _ in 0..<4 { app.buttons["remove-draft-photo-0"].tap() }
        XCTAssertFalse(app.buttons["draft-photo-0"].exists)
        XCTAssertTrue(app.buttons["open-voice"].exists)
        let undo = app.buttons["undo-photo-removal"]
        XCTAssertTrue(undo.waitForExistence(timeout: 2))
        undo.tap()
        XCTAssertTrue(app.buttons["draft-photo-0"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["draft-photo-1"].exists)
        XCTAssertFalse(app.buttons["open-voice"].exists)
    }

    func testFourPhotoLimitDisablesBothImportActionsAtLargeType() {
        let app = app(photos: true, largeType: true)
        openImportTools(app)
        XCTAssertFalse(app.buttons["attach-photos"].isEnabled)
        XCTAssertFalse(app.buttons["attach-photo-files"].isEnabled)
    }

    func testSendingPhotosShowsTranscriptPreviews() {
        let app = app(photos: true)
        let composer = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        composer.tap(); composer.typeText("Describe these photos")
        XCTAssertTrue(app.buttons["send"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["send"].isEnabled)
        app.buttons["send"].tap()
        let photo = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "message-photo-")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        photo.tap()
        XCTAssertTrue(app.navigationBars["Photo preview"].waitForExistence(timeout: 3))
    }
}
