import XCTest
import UIKit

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

    func testLiveLogoMovesWithoutShiftingTheComposer() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = launch()
        let route = app.buttons["route"], editor = app.textViews["composer"]
        XCTAssertTrue(route.waitForExistence(timeout: 6))
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        let start = editor.frame
        let bounds = CGRect(x: app.frame.midX - 105, y: route.frame.minY - 203, width: 210, height: 141)
        let before = try sampleLogo(in: bounds)
        capture("Live motion first frame")
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let next = try? self.sampleLogo(in: bounds) else { return false }
            return zip(before, next).filter { abs(Int($0.0) - Int($0.1)) > 8 }.count > 200
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 7), .completed)
        capture("Live motion second frame")
        // Save a short real-device-coordinate sequence for motion review.
        // Recording is confined to this isolated simulator fixture.
        for index in 0..<18 {
            capture(String(format: "Halo sample %02d", index))
        }
        XCTAssertEqual(editor.frame, start)
        XCTAssertTrue(app.buttons["chat-photo-menu"].isHittable)

        enter("First draft", in: editor)
        let focusedFrame = editor.frame
        let box = CGRect(x: app.frame.midX - 76, y: route.frame.minY - 165, width: 152, height: 124)
        let focused = try sampleLogo(in: box)
        let stillMoving = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let next = try? self.sampleLogo(in: box) else { return false }
            return zip(focused, next).filter { abs(Int($0.0) - Int($0.1)) > 8 }.count > 200
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [stillMoving], timeout: 6), .completed)
        XCTAssertEqual(editor.frame, focusedFrame)
        capture("Live logo while composing")
    }

    func testReducedMotionLeavesLogoStationary() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = launch(["-ReduceMotionFixture"])
        let route = app.buttons["route"]
        XCTAssertTrue(route.waitForExistence(timeout: 8))
        let bounds = CGRect(x: app.frame.midX - 105, y: route.frame.minY - 203, width: 210, height: 141)
        let first = try sampleLogo(in: bounds)
        capture("Reduced motion")
        let second = try sampleLogo(in: bounds)
        let differences = zip(first, second).filter { abs(Int($0.0) - Int($0.1)) > 8 }
        XCTAssertLessThan(differences.count, 8)
        XCTAssertTrue(app.textViews["composer"].isHittable)
    }

    private func sampleLogo(in box: CGRect) throws -> [UInt8] {
        let screen = XCUIScreen.main.screenshot().image
        let image = try XCTUnwrap(screen.cgImage)
        let scale = CGFloat(image.width) / screen.size.width
        let frame = try XCTUnwrap(image.cropping(to: box.applying(CGAffineTransform(scaleX: scale, y: scale))))
        var values = [UInt8](repeating: 0, count: 210 * 141)
        try values.withUnsafeMutableBytes { bytes in
            let bitmap = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 210, height: 141, bitsPerComponent: 8,
                                                 bytesPerRow: 210, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            bitmap.draw(frame, in: CGRect(x: 0, y: 0, width: 210, height: 141))
        }
        return values
    }

    func testSystemPickerPhotoOnlySendAndTextFollowUp() {
        let app = launch()
        let menu = app.buttons["chat-photo-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        menu.tap()
        app.buttons["Photos"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 8))
        // On iOS 26 the grid and every individual image share the same
        // "Photo, …" label prefix. Target an image, not its non-tappable parent.
        // The system picker can present a loading screen before the grid exists.
        let image = app.images.matching(NSPredicate(format: "identifier == %@ OR label BEGINSWITH[c] %@",
                                                     "PXGGridLayout-Info", "Photo,")).firstMatch
        let group = app.otherElements.matching(identifier: "PXGGridLayout-Group").firstMatch
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (image.exists && image.frame.width > 60) || (group.exists && group.frame.height > 60)
        }, object: nil)
        guard XCTWaiter.wait(for: [loaded], timeout: 90) == .completed else {
            capture("Photos did not load")
            add(XCTAttachment(string: app.debugDescription))
            return XCTFail("The seeded Photos grid did not appear")
        }
        capture("System photo library")
        let target: CGPoint
        if image.exists, image.frame.width > 60 {
            target = CGPoint(x: image.frame.midX, y: image.frame.midY)
        } else {
            // Earlier runtimes may expose only the three-column group.
            let box = group.frame
            target = CGPoint(x: box.minX + box.width / 6, y: box.minY + min(box.width / 6, box.height / 2))
        }
        XCTAssertTrue(app.frame.contains(target))
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: target.x, dy: target.y)).tap()
        let done = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Add' OR label == 'Done' OR label == 'Choose' OR label == 'Confirm'")).firstMatch
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            done.exists && done.isEnabled && done.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 12), .completed)
        done.tap()
        let photo = app.buttons["draft-photo-0"]
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        let send = app.buttons["send"]
        XCTAssertTrue(send.isEnabled)
        capture("Selected photo ready to send")
        send.tap()
        let answers = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "One photo received."))
        XCTAssertTrue(answers.firstMatch.waitForExistence(timeout: 10))
        capture("Sent photo without a caption")
        let field = app.textViews["composer"]
        enter("Describe the same photo.", in: field)
        send.tap()
        let followUp = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "The same photo arrived with your follow-up.")).firstMatch
        XCTAssertTrue(followUp.waitForExistence(timeout: 12))
        XCTAssertTrue(app.scrollViews["chat-transcript"].staticTexts["Describe the same photo."].exists)
        capture("Image reply and follow-up")
    }

    func testComposerGroupsThreeLeftAndTwoRightWithAndWithoutTheKeyboard() {
        let app = launch()
        let editor = app.textViews["composer"]
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        func checkRow(_ secondary: String) -> [CGFloat] {
            XCTAssertTrue(app.buttons[secondary].waitForExistence(timeout: 5))
            let frames = ["chat-tools", "chat-photo-menu", "reasoning-effort", secondary, "send"].map { app.buttons[$0].frame }
            for frame in frames {
                XCTAssertGreaterThanOrEqual(frame.width, 44)
                XCTAssertEqual(frame.midY, frames[0].midY, accuracy: 1)
            }
            for index in [0, 1, 3] {
                XCTAssertEqual(frames[index + 1].minX - frames[index].maxX, 0, accuracy: 1)
            }
            XCTAssertGreaterThan(frames[3].minX - frames[2].maxX, 32)
            XCTAssertLessThan(frames[0].minX, editor.frame.minX)
            XCTAssertGreaterThan(frames[4].maxX, editor.frame.maxX)
            return frames.map(\.midX)
        }
        let positions = checkRow("open-voice")
        capture("Composer grouped actions")
        editor.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 6))
        let typing = checkRow("expand-draft")
        for (before, after) in zip(positions, typing) { XCTAssertEqual(before, after, accuracy: 1) }
        capture("Composer grouped actions while typing")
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
        }
        for id in ["manage-draft-photos", "read-draft-photos"] {
            XCTAssertGreaterThanOrEqual(app.buttons[id].frame.height, 44)
            XCTAssertTrue(app.buttons[id].isHittable)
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
        XCTAssertTrue(confirm.label.contains("4 photos"))
        capture("Photo request confirmation")
        app.buttons["Back"].tap()
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertTrue(review.isEnabled)
        review.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let reply = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "4 photos received.")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 10))
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(review.waitForNonExistence(timeout: 5))
        let available = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.buttons["chat-tools"].isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [available], timeout: 5), .completed)
    }

    func testLandscapePhotoDraftAndKeyboardKeepSendVisible() {
        let device = XCUIDevice.shared
        // XCTest can abort a failing test through an Objective-C exception,
        // which bypasses Swift defer. Isolate the orientation of later tests.
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        let app = launch(["-ChatPhotosFixture"])
        device.orientation = .landscapeLeft
        let editor = app.textViews["composer"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        capture("Landscape photo draft")
        enter("Photo question", in: editor)
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
        let send = app.buttons["send"]
        capture("Landscape photo keyboard")
        XCTAssertTrue(send.isHittable)
        XCTAssertTrue(send.isEnabled)
        XCTAssertGreaterThanOrEqual(send.frame.width, 44)
        XCTAssertGreaterThanOrEqual(send.frame.height, 44)
        XCTAssertGreaterThanOrEqual(editor.frame.width, 100)
        XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY - 7)
        send.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "4 photos received.")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.scrollViews["chat-transcript"].staticTexts.matching(identifier: "Photo question").count, 1)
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

    func testImageModelPickerCanOverrideAutoAndReturnToIt() {
        let app = launch(["-ImageModelsFixture"])
        app.buttons["tab-Images"].tap()
        app.buttons["prompt-Lunar"].tap()
        let choose = app.buttons["image-choose-provider"]
        XCTAssertTrue(choose.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["image-submit"].exists)
        choose.tap()
        app.buttons["Studio"].tap()
        XCTAssertTrue(app.buttons["image-submit"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["image-stop"].exists)
        app.buttons["image-settings"].tap()
        let model = app.buttons["image-model"]
        XCTAssertTrue(model.waitForExistence(timeout: 5))
        XCTAssertEqual(model.value as? String, "Auto · lab/paint")
        model.tap()
        app.buttons["image-choice-vendor/gpt-image-1"].tap()
        XCTAssertEqual(model.value as? String, "vendor/gpt-image-1")
        model.tap()
        app.buttons["image-auto"].tap()
        XCTAssertEqual(model.value as? String, "Auto · lab/paint")
        XCTAssertTrue(app.buttons["image-submit"].isEnabled)
        app.buttons["tab-Chat"].tap()
        XCTAssertTrue(app.buttons["route"].label.contains("Brief"))
    }

    func testPromptStartersStayLocalAcrossTabChange() {
        let app = launch()
        app.buttons["tab-Images"].tap()
        let lunar = app.buttons["prompt-Lunar"]
        XCTAssertTrue(lunar.waitForExistence(timeout: 6))
        lunar.tap()
        let prompt = app.descendants(matching: .any).matching(identifier: "image-prompt").firstMatch
        XCTAssertTrue((prompt.value as? String)?.contains("silver moon") == true)
        XCTAssertTrue(app.buttons["image-choose-provider"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["image-submit"].exists)
        XCTAssertFalse(app.buttons["image-stop"].exists)
        app.buttons["tab-Chat"].tap()
        app.buttons["tab-Images"].tap()
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertTrue((prompt.value as? String)?.contains("silver moon") == true)
        app.buttons["prompt-Bloom"].tap()
        app.alerts["Replace this prompt?"].buttons["Cancel"].tap()
        XCTAssertTrue((prompt.value as? String)?.contains("silver moon") == true)
    }
}
