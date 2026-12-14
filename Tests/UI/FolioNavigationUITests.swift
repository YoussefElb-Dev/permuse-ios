import XCTest

final class FolioNavigationUITests: XCTestCase {
    private func launch(_ flags:[String] = []) -> XCUIApplication {
        let app=XCUIApplication(); app.launchArguments=["-PermuseUITest","-MotionFixture"] + flags; app.launch(); return app
    }
    private func capture(_ app:XCUIApplication,_ label:String) {
        let shot=XCTAttachment(screenshot:app.screenshot()); shot.name=label; shot.lifetime = .keepAlways; add(shot)
    }
    private func ready(_ control:XCUIElement,file:StaticString=#filePath,line:UInt=#line) {
        let hit=XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in control.exists && control.isHittable },object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[hit],timeout:6),.completed,file:file,line:line)
    }
    func testNavigationWalkthrough() {
        let app=launch(); let side=app.buttons["sidebar"]
        ready(side); side.tap(); let images=app.buttons["drawer-images"]; ready(images); images.tap()
        let prompt=app.descendants(matching:.any).matching(identifier:"image-prompt").firstMatch
        ready(prompt); capture(app,"Folio Images")
        app.buttons["tab-Explore"].tap(); let canvas=app.buttons["explore-canvas"]; ready(canvas); capture(app,"Folio Explore"); canvas.tap()
        let close=app.buttons["close-assistant-tool"]; ready(close); close.tap()
        app.buttons["tab-Library"].tap(); let thread=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'thread-'")).firstMatch
        ready(thread); capture(app,"Folio Library"); app.buttons["tab-Providers"].tap()
        ready(app.buttons["provider-Studio"]); capture(app,"Folio Providers")
        app.buttons["tab-Chat"].tap(); ready(side)
    }
    func testLargeTypeAndReducedMotionKeepSectionsReachable() {
        let app=launch(["-FolioLargeType","-ReduceMotionFixture"])
        let side=app.buttons["sidebar"]; ready(side); side.tap(); let images=app.buttons["drawer-images"]; ready(images); images.tap()
        let menu=app.buttons["section-switcher"]; ready(menu)
        XCTAssertGreaterThanOrEqual(menu.frame.height,44); XCTAssertTrue(app.windows.firstMatch.frame.contains(menu.frame))
        capture(app,"Folio large type"); menu.tap(); app.buttons["Library"].tap(); ready(menu)
        XCTAssertTrue(app.staticTexts["Conversations"].waitForExistence(timeout:4)); menu.tap(); app.buttons["Chat"].tap(); ready(side)
    }
    func testMirroredDrawerOpensFromLeadingEdgeAndDismissesAtOppositeGutter() {
        let app=launch(["-FolioRTL"]); let button=app.buttons["sidebar"]; ready(button)
        let start=app.coordinate(withNormalizedOffset:.init(dx:0.97,dy:0.52)), end=app.coordinate(withNormalizedOffset:.init(dx:0.29,dy:0.52))
        start.press(forDuration:0.12,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.12)
        let search=app.textFields["drawer-search"];ready(search)
        XCTAssertGreaterThan(search.frame.midX,app.windows.firstMatch.frame.midX)
        app.coordinate(withNormalizedOffset:.init(dx:0.035,dy:0.52)).tap(); ready(button)
    }
}
