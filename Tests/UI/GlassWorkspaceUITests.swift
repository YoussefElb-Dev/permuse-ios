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

    private func enter(_ content: String, in field: XCUIElement) {
        field.tap()
        field.typeText(content)
        // Wait until the last UIKit text event is committed. Key synthesis
        // and the next button tap run on different processes on iOS 26.
        let complete = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (field.value as? String) == content
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [complete], timeout: 10), .completed)
    }

    func testSystemPickerPhotoOnlySendAndTextFollowUp() {
        let app = launch()
        let menu = app.buttons["chat-photo-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        menu.tap()
        app.buttons["Photos"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 8))
        // The remote Photos view first presents only Cancel and a spinner.
        // XCTest cannot evaluate frame.size.height in a query predicate.
        // Wait for the grid to load, then inspect the resolved element frames.
        var thumbnail: XCUIElement?
        let screen = app.windows.firstMatch.frame
        let populated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let candidates = app.cells.allElementsBoundByIndex
            for cell in candidates.prefix(20) {
                let box = cell.frame
                guard box.width > 60, box.width < screen.width * 0.55,
                      abs(box.height - box.width) < 24, screen.contains(CGPoint(x: box.midX, y: box.midY)),
                      cell.isHittable else { continue }
                thumbnail = cell
                return true
            }
            let labeled = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH[c] 'Photo,'")).firstMatch
            if labeled.exists && labeled.isHittable { thumbnail = labeled; return true }
            return false
        }, object: nil)
        let result = XCTWaiter.wait(for: [populated], timeout: 25)
        capture("System photo library")
        guard result == .completed, let thumbnail else {
            add(XCTAttachment(string: app.debugDescription))
            return XCTFail("The seeded Photos grid did not appear")
        }
        thumbnail.tap()
        let done = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Add' OR label == 'Done' OR label == 'Choose' OR label == 'Confirm'")).firstMatch
        if done.waitForExistence(timeout: 5), done.isHittable {
            done.tap()
        }
        let photo = app.buttons["draft-photo-0"]
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        let send = app.buttons["send"]
        XCTAssertTrue(send.isEnabled)
        capture("Selected photo ready to send")
        send.tap()
        let answers = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "One photo received."))
        XCTAssertTrue(answers.firstMatch.waitForExistence(timeout: 10))
        let field = app.textViews["composer"]
        enter("Describe the same photo.", in: field)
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
        let screen = app.windows.firstMatch.frame
        for index in 0..<4 {
            let preview = app.buttons["draft-photo-\(index)"]
            XCTAssertTrue(screen.contains(preview.frame))
            XCTAssertTrue(preview.isHittable)
            XCTAssertGreaterThanOrEqual(app.buttons["remove-draft-photo-\(index)"].frame.height, 44)
            XCTAssertGreaterThanOrEqual(app.buttons["edit-draft-photo-\(index)"].frame.height, 44)
        }
        capture("Four photo draft")
        enter("Compare these pictures.", in: editor)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 6))
        XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        capture("Photo composer above keyboard")
        send.tap()
        let answer = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "4 photos received.")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 8))
        XCTAssertTrue(app.scrollViews["chat-transcript"].staticTexts["Compare these pictures."].exists)
        XCTAssertEqual(editor.value as? String ?? "", "")
        capture("Sent four photos")
    }

    func testReviewBackAndConfirmPhotoRequestReturnsToTranscript() {
        let app = launch(["-ChatPhotosFixture"])
        app.buttons["tab-Explore"].tap()
        let preview = app.buttons["explore-preview"]
        for _ in 0..<6 where !preview.isHittable { app.swipeUp() }
        XCTAssertTrue(preview.isHittable)
        preview.tap()
        let review = app.buttons["review-exact-request"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        review.tap()
        let confirm = app.buttons["confirm-reviewed-send"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        capture("Photo request confirmation")
        app.buttons["Back"].tap()
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertTrue(review.isEnabled)
        review.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let reply = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "4 photos received.")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["chat-tools"].isHittable)
        XCTAssertFalse(confirm.exists)
        XCTAssertFalse(review.exists)
    }

    func testLandscapePhotoDraftAndKeyboardKeepSendVisible() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original }
        let app = launch(["-ChatPhotosFixture"])
        device.orientation = .landscapeLeft
        let editor = app.textViews["composer"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        enter("Photo question", in: editor)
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
