import XCTest

final class ProviderSetupUITests: XCTestCase {
    private func launch(_ flags: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest"] + flags
        app.launch()
        app.buttons["tab-Providers"].tap()
        return app
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication,
                        file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<5 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, file: file, line: line)
    }

    // Wait for the confirmation sheet to finish presenting before tapping. A
    // matching button exists before iOS finishes moving it to its final frame.
    private func confirmTestPrompt(in app: XCUIApplication) {
        let alert = app.alerts["Send a test prompt?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let send = alert.buttons["Send test"]
        var lastFrame = CGRect.zero
        let stable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard send.exists else { return false }
            let frame = send.frame
            defer { lastFrame = frame }
            return !frame.isEmpty && frame == lastFrame && send.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [stable], timeout: 6), .completed)
        send.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
    }

    func testFailedCatalogAllowsManualModelAndSeparateConsentedReply() {
        let app = launch()
        app.buttons["addCustom"].tap()
        app.textFields["name"].tap()
        app.textFields["name"].typeText("Manual fixture")
        app.textFields["base"].tap()
        app.textFields["base"].typeText("https://manual.example/v1")
        app.buttons["saveProvider"].tap()
        let row = app.buttons["provider-Manual fixture"]
        XCTAssertTrue(row.waitForExistence(timeout: 5)); row.tap()
        let catalog = app.descendants(matching: .any).matching(identifier: "setupCatalogResult").firstMatch
        let failed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Discovery needs attention"), object: catalog)
        XCTAssertEqual(XCTWaiter.wait(for: [failed], timeout: 5), .completed)
        let choose = app.buttons["chooseModel"]
        reveal(choose, in: app); choose.tap()
        let manual = app.textFields["manualID"]
        XCTAssertTrue(manual.waitForExistence(timeout: 3)); manual.tap()
        manual.typeText("fixture/exact\n")
        let use = app.buttons["useManual"]
        reveal(use, in: app); use.tap()
        let review = app.buttons["reviewSetupReply"]
        reveal(review, in: app); review.tap()
        let consent = app.alerts["Send a test prompt?"]
        XCTAssertTrue(consent.waitForExistence(timeout: 3))
        let detail = consent.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        XCTAssertTrue(detail.contains("https://manual.example/v1"))
        XCTAssertTrue(detail.contains("fixture/exact")); XCTAssertTrue(detail.contains("charge"))
        XCTAssertTrue(detail.contains("Reply with the word OK."))
        consent.buttons["Cancel"].tap()
        let result = app.staticTexts["setupReplyResult"]
        XCTAssertFalse(result.exists)
        review.tap(); confirmTestPrompt(in: app)
        // The result text appears only after the fixture reply finishes; wait for it on the screen.
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: result)
        let waited = XCTWaiter.wait(for: [appeared], timeout: 30)
        // The fixture answer is local; a miss means the button tap was lost, not a slow provider.
        if waited != .completed, review.isEnabled && review.isHittable {
            review.tap(); confirmTestPrompt(in: app)
            // An expectation can only be awaited once; wait on the element again instead.
            let retried = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: result)
            XCTAssertEqual(XCTWaiter.wait(for: [retried], timeout: 30), .completed)
        }
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("Test reply received"))
        app.buttons["tab-Chat"].tap()
        XCTAssertFalse(app.buttons["Copy reply"].exists, "Setup must not create a conversation")
    }

    func testVisionCheckRequiresConsentAndCancelDoesNotSend() {
        let app = launch(["-MotionFixture"])
        app.buttons["provider-Studio"].tap()
        let test = app.buttons["reviewVisionTest"]
        reveal(test, in: app); test.tap()
        let alert = app.alerts["Send a generated test image?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["Send image test"].exists)
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(test.isEnabled)
        XCTAssertFalse(app.staticTexts["setupReplyResult"].exists)
    }

    func testCatalogSuccessDoesNotMaskReplyFailure() {
        let app = launch(["-MotionFixture", "-OfflineReplyFixture"])
        app.buttons["provider-Studio"].tap()
        app.buttons["checkSetupCatalog"].tap()
        let catalog = app.descendants(matching: .any).matching(identifier: "setupCatalogResult").firstMatch
        let listed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "3 discovered"), object: catalog)
        XCTAssertEqual(XCTWaiter.wait(for: [listed], timeout: 5), .completed)
        let review = app.buttons["reviewSetupReply"]
        reveal(review, in: app); review.tap()
        confirmTestPrompt(in: app)
        let result = app.staticTexts["setupReplyResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("offline"))
        XCTAssertTrue(review.isEnabled)
    }

    func testInvalidEndpointBlocksSaveAndExplainsHowToFixIt() {
        let app = launch()
        app.buttons["addCustom"].tap()
        app.textFields["name"].tap()
        app.textFields["name"].typeText("Offline fixture")
        app.textFields["base"].tap()
        app.textFields["base"].typeText("http://manual.example/v1")
        XCTAssertFalse(app.buttons["saveProvider"].isEnabled)
        let issue = app.staticTexts["setupEndpointIssue"]
        XCTAssertTrue(issue.waitForExistence(timeout: 3))
        XCTAssertTrue(issue.label.contains("HTTPS"))
    }
}
