import XCTest

final class GlassWorkspaceUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launch(_ flags: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture", "-ValidateImageFixture"] + flags
        app.launch()
        return app
    }

    private func capture(_ name: String) {
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        item.name = name; item.lifetime = .keepAlways; add(item)
    }

    func testSystemPickerPhotoOnlySendAndTextFollowUp() {
        let app = launch()
        let menu = app.buttons["chat-photo-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        menu.tap()
        app.buttons["Photos"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 8))
        let cell = app.collectionViews.cells.matching(NSPredicate(format: "label CONTAINS[c] 'photo' AND label != 'Photos'")).firstMatch
        let grid = app.collectionViews.cells.matching(NSPredicate(format: "frame.size.height >= 70 AND frame.size.width >= 70 AND frame.size.width < 210")).firstMatch
        capture("System photo library")
        if cell.waitForExistence(timeout: 4) { cell.tap() }
        else {
            XCTAssertTrue(grid.waitForExistence(timeout: 5))
            grid.tap()
        }
        let add = app.buttons["Add"]
        if add.waitForExistence(timeout: 3) { add.tap() }
        let photo = app.buttons["draft-photo-0"]
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        let send = app.buttons["send"]
        XCTAssertTrue(send.isEnabled)
        capture("Selected photo ready to send")
        send.tap()
        let answers = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "One photo received."))
        XCTAssertTrue(answers.firstMatch.waitForExistence(timeout: 10))
        let field = app.textViews["composer"]
        field.tap(); field.typeText("Describe the same photo.")
        send.tap()
        let two = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in answers.count == 2 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [two], timeout: 10), .completed)
        capture("Image reply and follow-up")
    }

    func testComposerUsesReadingWidthAndPhotoActionsStayReachable() {
        let app = launch(["-ChatPhotosFixture"])
        let editor = app.textViews["composer"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let width = app.windows.firstMatch.frame.width
        XCTAssertGreaterThanOrEqual(editor.frame.width, width * 0.70)
        let tools = app.buttons["chat-tools"], send = app.buttons["send"]
        XCTAssertGreaterThanOrEqual(tools.frame.width, 44)
        XCTAssertGreaterThanOrEqual(send.frame.width, 44)
        XCTAssertGreaterThanOrEqual(tools.frame.minY, editor.frame.maxY - 1)
        capture("Four photo draft")
        editor.tap(); editor.typeText("Compare these pictures.")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 6))
        XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        capture("Photo composer above keyboard")
        send.tap()
        let answer = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "4 photos received.")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 8))
        capture("Sent four photos")
    }

    func testLandscapePhotoDraftAndKeyboardKeepSendVisible() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original }
        let app = launch(["-ChatPhotosFixture"])
        device.orientation = .landscapeLeft
        let editor = app.textViews["composer"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        editor.tap()
        editor.typeText("Photo question")
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
        let send = app.buttons["send"]
        XCTAssertTrue(send.isHittable)
        XCTAssertGreaterThanOrEqual(editor.frame.width, 100)
        XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY + 1)
        capture("Landscape photo keyboard")
        send.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "4 photos received.")).firstMatch.waitForExistence(timeout: 10))
    }

    func testLibraryManagementAndAppearanceOpenFromTopBars() {
        let app = launch()
        app.buttons["tab-Library"].tap()
        let manager = app.buttons["manage-conversations"]
        XCTAssertTrue(manager.waitForExistence(timeout: 6))
        manager.tap()
        app.buttons["Archive"].tap()
        XCTAssertTrue(app.staticTexts["No conversations here."].waitForExistence(timeout: 6))
        app.buttons["tab-Providers"].tap()
        let theme = app.buttons["open-appearance"]
        XCTAssertTrue(theme.waitForExistence(timeout: 6))
        theme.tap()
        let oled = app.buttons["OLED"]
        XCTAssertTrue(oled.waitForExistence(timeout: 6))
        capture("Appearance and tab customization")
        oled.tap()
        let black = app.buttons["Black glass"]
        XCTAssertTrue(black.waitForExistence(timeout: 6))
        black.tap()
        XCTAssertTrue(black.isSelected)
    }

    func testOfflineExamplesBecomeEditableDrafts() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest"]
        app.launch()
        app.buttons["Offline tools"].tap()
        let command = app.buttons["command-example-calc"]
        XCTAssertTrue(command.waitForExistence(timeout: 6))
        command.tap()
        let field = app.textViews["composer"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "/calc 12 * 4")
        app.buttons["run-offline"].tap()
        XCTAssertTrue(app.staticTexts["48"].waitForExistence(timeout: 5))
    }

    func testPromptStartersStayLocalAcrossTabChange() {
        let app = launch()
        app.buttons["tab-Images"].tap()
        let lunar = app.buttons["prompt-Lunar"]
        XCTAssertTrue(lunar.waitForExistence(timeout: 6))
        lunar.tap()
        let prompt = app.descendants(matching: .any).matching(identifier: "image-prompt").firstMatch
        XCTAssertTrue((prompt.value as? String)?.contains("silver moon") == true)
        XCTAssertFalse(app.buttons["image-submit"].isEnabled)
        app.buttons["tab-Chat"].tap()
        app.buttons["tab-Images"].tap()
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertTrue((prompt.value as? String)?.contains("silver moon") == true)
        app.buttons["prompt-Bloom"].tap()
        app.alerts["Replace this prompt?"].buttons["Cancel"].tap()
        XCTAssertTrue((prompt.value as? String)?.contains("silver moon") == true)
    }
}
