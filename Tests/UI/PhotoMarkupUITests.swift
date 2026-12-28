import XCTest

final class PhotoMarkupUITests: XCTestCase {
    func testCropUndoAndCoverPreserveAllFourDraftAttachments() {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture", "-ChatPhotosFixture"]
        app.launch()
        let menu = app.buttons["manage-draft-photos"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        menu.tap()
        let move = app.buttons["edit-draft-photo-0"]
        XCTAssertTrue(move.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(move.frame.height, 44)
        let markup = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                       "markup-photo-0", "Mark up photo")).firstMatch
        XCTAssertTrue(markup.waitForExistence(timeout: 5))
        markup.tap()
        let canvas = app.descendants(matching: .any).matching(identifier: "markup-canvas").firstMatch
        let save = app.buttons["markup-save"]
        let undo = app.buttons["markup-undo"]
        func waitForEnabled(_ element: XCUIElement, _ enabled: Bool) {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                element.exists && element.isEnabled == enabled
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        }
        func drag() {
            let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.44))
            let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.56))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        waitForEnabled(app.buttons["markup-Crop"], true)
        XCTAssertFalse(save.isEnabled)
        drag()
        waitForEnabled(undo, true)
        undo.tap()
        waitForEnabled(app.buttons["markup-Cover"], true)
        XCTAssertFalse(save.isEnabled)
        app.buttons["markup-Cover"].tap()
        drag()
        waitForEnabled(save, true)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 6))
        waitForEnabled(app.buttons["send"], true)
        for index in 0..<4 { XCTAssertTrue(app.buttons["draft-photo-\(index)"].exists) }
    }
}
