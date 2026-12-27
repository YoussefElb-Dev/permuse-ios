import XCTest
import UIKit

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
    func testBottomNavigatorIsLowAndComposerClearsItAndTheKeyboard() {
        let device = XCUIDevice.shared, previous = device.orientation
        device.orientation = .portrait
        defer { device.orientation = previous }
        let app = launch(), tab = app.buttons["tab-Chat"], tools = app.buttons["chat-tools"]
        ready(tab); ready(tools)
        let window = app.windows.firstMatch.frame
        let gap = window.maxY - tab.frame.maxY
        // These are the *control* frames, not the full-screen bar background. On iOS 26
        // a second home inset left ~50 pt visible below the pill in the 1.8 recording.
        if #available(iOS 26, *) { XCTAssertLessThanOrEqual(gap, 40) }
        else { XCTAssertLessThanOrEqual(gap, 39) } // home inset + material capsule stroke/padding
        // UIKit owns this control on iOS 26: the iPhone 17 reports a 54-point tab.
        if #available(iOS 26, *) { XCTAssertLessThanOrEqual(tab.frame.height, 54) }
        else { XCTAssertLessThanOrEqual(tab.frame.height, 50) }
        XCTAssertGreaterThanOrEqual(gap, 0)
        XCTAssertLessThanOrEqual(tools.frame.maxY, tab.frame.minY + 1)
        app.buttons["tab-Library"].tap(); ready(app.staticTexts["Conversations"])
        tab.tap(); ready(tools)
        let composer = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        composer.tap(); composer.typeText("Draft at the keyboard")
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(tools.frame.maxY, keyboard.frame.minY + 1)
        app.buttons["send"].tap()
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in
            !keyboard.exists && tab.exists && tab.isHittable && abs(window.maxY - tab.frame.maxY - gap) <= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 6), .completed)
    }
    func testSentChatPillsAlignAndOptionsStayBesideTitle() throws {
        let device = XCUIDevice.shared, previous = device.orientation
        device.orientation = .portrait
        defer { device.orientation = previous }
        let app = launch()
        let field = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        ready(field); field.tap(); field.typeText("Check chat layout"); app.buttons["send"].tap()
        ready(app.buttons["Copy reply"])
        let options = app.buttons["conversation-options"]
        ready(options)
        XCTAssertGreaterThan(options.frame.minX, app.windows.firstMatch.frame.midX)
        XCTAssertGreaterThanOrEqual(options.frame.width, 44)

        // Compare the painted pills, not UITabBar's full-width hosting view.
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "Completed reply - title, composer and navigator"
        attachment.lifetime = .keepAlways
        add(attachment)
        let shot = screenshot.image
        let image = try XCTUnwrap(shot.cgImage)
        let scale = CGFloat(image.width) / shot.size.width
        func edges(at y: CGFloat) throws -> (Int, Int) {
            let row = try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: floor(y * scale), width: CGFloat(image.width), height: 1)))
            var bytes = [UInt8](repeating: 0, count: row.width * 4)
            try bytes.withUnsafeMutableBytes { raw in
                let ctx = try XCTUnwrap(CGContext(data: raw.baseAddress, width: row.width, height: 1, bitsPerComponent: 8,
                    bytesPerRow: row.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                ctx.draw(row, in: CGRect(x: 0, y: 0, width: CGFloat(row.width), height: 1))
            }
            let lit = (0..<row.width).filter { bytes[$0 * 4] > 33 }
            return (try XCTUnwrap(lit.first), try XCTUnwrap(lit.last))
        }
        let composer = try edges(at: app.buttons["send"].frame.midY)
        let navigator = try edges(at: app.buttons["tab-Chat"].frame.midY)
        XCTAssertLessThanOrEqual(CGFloat(abs(composer.0 - navigator.0)), 2 * scale)
        XCTAssertLessThanOrEqual(CGFloat(abs(composer.1 - navigator.1)), 2 * scale)
    }
    func testComposerSelectionGrowsUpwardAndKeepsTheToolbarStable() {
        let app = launch()
        let editor = app.textViews["composer"]
        ready(editor)
        let idle = editor.frame
        editor.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        editor.typeText("Red Blue Sky")
        let frame = editor.frame
        XCTAssertEqual(frame.height, idle.height, accuracy: 1)
        XCTAssertEqual(frame.width, idle.width, accuracy: 1)
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 58, dy: 18)).doubleTap()
        editor.typeText("Green")
        XCTAssertEqual(editor.value as? String, "Red Green Sky")
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.width - 10, dy: 18)).tap()
        let send = app.buttons["send"].frame
        for chunk in [" over the trees and the sea", "\nTwo", "\nThree", "\nFour", "\nFive"] {
            editor.typeText(chunk)
            XCTAssertEqual(editor.frame.maxY, frame.maxY, accuracy: 1)
            XCTAssertGreaterThanOrEqual(editor.frame.height, frame.height)
            XCTAssertLessThanOrEqual(editor.frame.height, 88)
            XCTAssertEqual(editor.frame.width, frame.width, accuracy: 1)
            XCTAssertEqual(app.buttons["send"].frame.midY, send.midY, accuracy: 1)
            XCTAssertTrue(app.keyboards.firstMatch.exists)
        }
        let expanded = editor.frame
        XCTAssertGreaterThan(expanded.height, frame.height + 20)
        XCTAssertEqual(editor.value as? String, "Red Green Sky over the trees and the sea\nTwo\nThree\nFour\nFive")
        editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5))
        XCTAssertEqual(editor.frame, expanded)
        XCTAssertEqual(editor.value as? String, "Red Green Sky over the trees and the sea\nTwo\nThree\nFour")
    }

    func testComposerHasInlinePhotoPickerAndTappingOutsideDismissesKeyboard() {
        let app = launch()
        let photoMenu = app.buttons["chat-photo-menu"]
        ready(photoMenu)

        let composer = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        XCTAssertLessThanOrEqual(composer.frame.height, 46)
        composer.tap(); composer.typeText("Tap outside to dismiss")
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        // Tap in actual content space, never at a fixed percentage that may
        // now be inside the taller editor or a provider button.
        let sidebar = app.buttons["sidebar"]
        let outsideY = (sidebar.frame.maxY + composer.frame.minY) / 2
        let outsideX = app.windows.firstMatch.frame.minX + 34
        XCTAssertLessThan(outsideY, composer.frame.minY)
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: outsideX, dy: outsideY)).tap()

        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !keyboard.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
    }
    func testWorkspaceCanvasReachesBothScreenEdges() throws {
        let device = XCUIDevice.shared, previous = device.orientation
        device.orientation = .portrait
        defer { device.orientation = previous }
        let app = launch(), sidebar = app.buttons["sidebar"]
        ready(sidebar)

        func checkSurface(_ name: String, xFraction: CGFloat) throws {
            let shot = XCUIScreen.main.screenshot()
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
            let image = try XCTUnwrap(shot.image.cgImage)
            let x = Int(CGFloat(image.width) * xFraction), margin = image.width / 64
            func sample(_ y: Int) throws -> [UInt8] {
                let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
                var rgba = [UInt8](repeating: 0, count: 4)
                try rgba.withUnsafeMutableBytes { bytes in
                    let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                        bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                }
                return Array(rgba.prefix(3))
            }
            let canvas = try sample(image.height / 4)
            // The #0A0A0C canvas dims under the drawer's 32% black scrim.
            let expected = name == "Chat edges" ? [10, 10, 12] : [7, 7, 8]
            XCTAssertTrue(zip(canvas, expected).allSatisfy { abs(Int($0.0) - $0.1) <= 2 },
                          "Unexpected black glass surface: \(name) \(canvas)")
            for y in [margin, image.height - 1 - margin] {
                let edge = try sample(y)
                XCTAssertTrue(zip(edge, canvas).allSatisfy { abs(Int($0.0) - Int($0.1)) <= 1 },
                              "\(name) at y=\(y): edge \(edge), interior \(canvas)")
            }
        }

        try checkSurface("Chat edges", xFraction: 0.18)
        sidebar.tap()
        let close = app.buttons["drawer-close"]; ready(close)
        XCTAssertEqual(close.label, "Close sidebar")
        // Sample the exposed chat card, not the drawer: the 1.7 drawer was already uniform.
        try checkSurface("Exposed chat card edges", xFraction: 0.90)
        close.tap(); ready(sidebar)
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
        XCTAssertLessThanOrEqual(app.windows.firstMatch.frame.maxY - menu.frame.maxY, 36)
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
