import XCTest

final class ImageStudioStyleUITests: XCTestCase {
    func testStylePreservesDraftAcrossTabsAndCanBeRemoved() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PermuseUITest", "-MotionFixture"]
        app.launch()
        app.buttons["tab-Images"].tap()
        let starter = app.buttons["prompt-Lunar"]
        XCTAssertTrue(starter.waitForExistence(timeout: 6))
        starter.tap()
        let prompt = app.descendants(matching: .any).matching(identifier: "image-prompt").firstMatch
        let original = prompt.value as? String
        XCTAssertTrue(original?.contains("silver moon") == true)
        let style = app.buttons["image-style"]
        style.tap()
        app.buttons["Watercolor"].tap()
        XCTAssertTrue(app.staticTexts["Added to your prompt"].waitForExistence(timeout: 5))
        XCTAssertEqual(prompt.value as? String, original)
        app.buttons["tab-Chat"].tap()
        app.buttons["tab-Images"].tap()
        XCTAssertTrue(style.waitForExistence(timeout: 5))
        XCTAssertEqual(style.value as? String, "Watercolor")
        style.tap()
        app.buttons["No preset"].tap()
        XCTAssertTrue(app.staticTexts["Added to your prompt"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(prompt.value as? String, original)
    }
}
