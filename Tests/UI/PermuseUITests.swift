import XCTest
import UIKit

final class PermuseUITests: XCTestCase {
    private func app(_ flags: [String] = []) -> XCUIApplication {
        let app = XCUIApplication(); app.launchArguments = ["-PermuseUITest"] + flags; app.launch(); return app
    }
    private func drag(_ app: XCUIApplication, from: CGFloat, to: CGFloat) {
        let a = app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.52))
        let b = app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.52))
        a.press(forDuration: 0.12, thenDragTo: b, withVelocity: .slow, thenHoldForDuration: 0.18)
    }
    private func send(_ question: String, in app: XCUIApplication) {
        let field = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        field.tap(); field.typeText(question); app.buttons["send"].tap()
    }
    private func waitForHit(_ element: XCUIElement, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard element.exists else { return false }
            // The accessibility tree can publish a button before layout assigns its frame.
            let frame = element.frame
            return !frame.isNull && !frame.isInfinite && !frame.isEmpty && element.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: timeout), .completed, file: file, line: line)
    }
    func testDrawerPullCanCancelThenCloseAndReopenFromEdge() {
        let app = app(); app.buttons["sidebar"].tap()
        drag(app, from: 0.69, to: 0.61)
        waitForHit(app.buttons["Close sidebar"])
        drag(app, from: 0.69, to: 0.15)
        XCTAssertTrue(app.buttons["sidebar"].waitForExistence(timeout: 3))
        drag(app, from: 0.035, to: 0.69)
        XCTAssertTrue(app.textFields["drawer-search"].waitForExistence(timeout: 3))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.53)).tap()
        waitForHit(app.buttons["sidebar"])
    }
    // The same test is recorded on the native simulator for the motion preview.
    func testMotionWalkthrough() {
        let app = app(["-MotionFixture"])
        app.buttons["sidebar"].tap()
        let subject = "Reading notes"
        let pin = app.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", "Pin chat", subject)).firstMatch
        waitForHit(pin)
        let target = pin.identifier
        XCTAssertTrue(target.hasPrefix("drawer-pin-"))
        app.buttons[target].tap()
        XCTAssertTrue(app.staticTexts["Pinned"].waitForExistence(timeout: 3))
        let undo = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", target, "Unpin chat")).firstMatch
        waitForHit(undo)
        XCTAssertEqual(undo.label, "Unpin chat")
        XCTAssertEqual(undo.value as? String, subject)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", "Pin chat", "Ideas for the weekend")).firstMatch.isHittable)
        XCTAssertFalse(app.buttons["sidebar"].exists, "Pinning must not open the row behind the moving control")
        undo.tap()
        waitForHit(pin)
        XCTAssertEqual(pin.identifier, target)
        pin.tap()
        waitForHit(undo)
        app.buttons["Close sidebar"].tap()
        waitForHit(app.buttons["sidebar"])
        XCTAssertTrue(app.staticTexts["What’s on your mind?"].exists, "Pin must leave the active chat unchanged")
        app.buttons["sidebar"].tap()
        waitForHit(undo)
        XCTAssertEqual(undo.label, "Unpin chat")
        drag(app, from: 0.68, to: 0.12)
        XCTAssertTrue(app.buttons["sidebar"].waitForExistence(timeout: 3))
        send("Where should I begin?", in: app)
        let answer = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "change your mind")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["Copy reply"].exists)
    }
    func testReducedMotionCanDismissAndStopWithPartialText() {
        let app = app(["-MotionFixture", "-ReduceMotionFixture", "-HoldReplyFixture"])
        app.buttons["sidebar"].tap(); app.buttons["Close sidebar"].tap()
        send("Keep what arrives", in: app)
        let partial = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Start with the question")).firstMatch
        XCTAssertTrue(partial.waitForExistence(timeout: 8))
        let options = app.buttons["conversation-options"]
        XCTAssertEqual(options.value as? String, "Streaming response…")
        app.buttons["stop"].tap()
        XCTAssertTrue(app.staticTexts["Stopped by you."].waitForExistence(timeout: 3))
        XCTAssertNotEqual(options.value as? String, "Streaming response…")
        XCTAssertTrue(partial.exists); XCTAssertTrue(app.buttons["send"].exists)
        XCTAssertFalse(app.buttons["retry-reply"].exists)
    }
    func testFailedRequestReturnsControlToComposer() {
        let app = app(["-MotionFixture", "-OfflineReplyFixture"])
        send("A fixture error", in: app)
        let note = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "offline")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 8)); XCTAssertTrue(app.buttons["send"].exists)
        XCTAssertFalse(app.buttons["stop"].exists)
        waitForHit(app.buttons["retry-reply"])
        XCTAssertTrue(app.buttons["retry-reply"].isEnabled)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Offline reply and retry control"
        capture.lifetime = .keepAlways
        add(capture)

        // Reopen the same failure with the online fixture and retry without retyping.
        app.terminate()
        app.launchArguments = ["-PermuseUITest", "-KeepLibrary"]
        app.launch()
        let retry = app.buttons["retry-reply"]
        waitForHit(retry)
        retry.tap()
        XCTAssertTrue(app.buttons["Copy reply"].waitForExistence(timeout: 10))
        XCTAssertFalse(retry.exists)
        XCTAssertFalse(note.exists)
        let transcript = app.scrollViews["chat-transcript"]
        XCTAssertTrue(transcript.waitForExistence(timeout: 5))
        let prompts = transcript.staticTexts.matching(NSPredicate(format: "label == %@", "A fixture error"))
        XCTAssertEqual(prompts.count, 1, "Retry must reuse the existing user message")
    }
    func testRenameFromConversationOptions() {
        let app = app(["-MotionFixture"])
        send("Working name", in: app)
        let options = app.buttons["conversation-options"]
        waitForHit(options)
        options.tap()
        app.buttons["Rename conversation"].tap()
        let alert = app.alerts["Rename conversation"]
        let name = alert.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText(" revised")
        alert.buttons["Save"].tap()
        let renamed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "revised"), object: options)
        XCTAssertEqual(XCTWaiter.wait(for: [renamed], timeout: 4), .completed)
    }
    func testQuickLongPressKeepsOtherMessageActionsAvailable() {
        let app = app(["-MotionFixture", "-chat.longPressAction", "quote"])
        send("A question to quote", in: app)
        XCTAssertTrue(app.buttons["Copy reply"].waitForExistence(timeout: 10))
        let actions = app.buttons.matching(identifier: "message-actions").firstMatch
        // The row settles under the keyboard animation; give the hit area its full frame time.
        waitForHit(actions, timeout: 15)
        actions.tap()
        XCTAssertTrue(app.buttons["Edit and resend"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Bookmark message"].exists)
        XCTAssertTrue(app.buttons["Branch from here"].exists)
        XCTAssertTrue(app.buttons["Copy message"].exists)
        XCTAssertTrue(app.buttons["Reply"].exists)
        app.buttons["Quote in reply"].tap()
        let field = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        let quoted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "> A question to quote"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [quoted], timeout: 4), .completed)
    }
    func testReadingPositionAndUnreadReplySurviveReopeningUntilJump() {
        let app = app(["-MotionFixture", "-chat.readingSize", "extraLarge"])
        // A tall prompt makes the first question and latest reply separate scroll targets.
        send(String(repeating: "abcdefghij ", count: 65), in: app)
        let jump = app.buttons["jump-to-latest"]
        let transcript = app.scrollViews["chat-transcript"]
        waitForHit(transcript)
        // Scroll to the top deterministically: one swipe may not leave the end on a slow simulator.
        for _ in 0..<6 where jump.exists == false { transcript.swipeDown() }
        XCTAssertTrue(jump.exists, "The transcript must show the jump control once it is scrolled up")
        // The reading position survives two relaunches: the jump control proves we are still
        // away from the reply until we ask to go back to it. Unread counting is covered by
        // StudioTests; here, following the reply to its end has already marked it read.
        for _ in 0..<2 {
            app.terminate()
            app.launchArguments = ["-PermuseUITest", "-KeepLibrary", "-chat.readingSize", "extraLarge"]
            app.launch()
            waitForHit(jump)
            XCTAssertTrue(jump.exists)
        }
        jump.tap()
        waitForHit(app.buttons["Copy reply"])
        XCTAssertFalse(jump.exists)
    }
    func testLimitedReplyCanBeContinuedInAnEditableDraft() {
        let app = app(["-MotionFixture", "-LengthReplyFixture"])
        send("A long answer", in: app)
        let action = app.buttons["continue-reply"]
        XCTAssertTrue(action.waitForExistence(timeout: 8)); action.tap()
        // The composer can be rebuilt while the continuation is inserted; resolve it fresh.
        let field = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        let prepared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (field.value as? String)?.contains("> Start with the question") == true
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [prepared], timeout: 8), .completed)
        XCTAssertTrue(app.buttons["send"].isEnabled); XCTAssertFalse(app.buttons["stop"].exists)
    }
    func testLocalWeatherPromptsForWhenInUseAccessAndExplainsDenial() {
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["-PermuseUITest", "-MotionFixture", "-WeatherPermissionFixture"]
        app.launch()
        send("What's the weather?", in: app)
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        let deny = alert.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Don' AND label ENDSWITH[c] 'Allow'" )).firstMatch
        XCTAssertTrue(deny.exists); deny.tap()
        let recovery = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Location Services")).firstMatch
        XCTAssertTrue(recovery.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["stop"].exists)
    }

    func testChatReadingSizePersistsAndQuotingKeepsReplyEditable() {
        let app = app(["-MotionFixture"])
        XCTAssertTrue(app.buttons["sidebar"].waitForExistence(timeout: 5))
        app.buttons["chat-tools"].tap()
        let size = app.buttons["chat-reading-size"]
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        size.tap(); app.buttons["Extra large"].tap(); app.buttons["Done"].tap()
        let input = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5)); input.tap(); input.typeText("A first thought")
        app.buttons["send"].tap()
        XCTAssertTrue(app.buttons["Copy reply"].waitForExistence(timeout: 10))
        input.tap(); input.typeText("My follow-up")
        let quote = app.buttons["Quote reply"]
        XCTAssertTrue(quote.waitForExistence(timeout: 5)); quote.tap()
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in
            guard let draft = input.value as? String else { return false }
            return draft.hasPrefix("My follow-up\n\nQuoted ") && draft.contains("> Start with the question")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["send"].exists); XCTAssertFalse(app.buttons["stop"].exists)
        app.terminate(); app.launchArguments = ["-PermuseUITest", "-KeepLibrary"]; app.launch()
        app.buttons["chat-tools"].tap()
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        XCTAssertEqual(size.value as? String, "Extra large"); size.tap()
        app.buttons["Standard"].tap(); app.buttons["Done"].tap()
    }

    func testManualLocationReviewAddsTextWithoutSendingOrAskingForGPS() {
        let app = app()
        app.buttons["chat-tools"].tap()
        let location = app.buttons["device-location"]
        XCTAssertTrue(location.waitForExistence(timeout:5)); location.tap()
        let field = app.textFields["City or place"]
        XCTAssertTrue(field.waitForExistence(timeout:5)); field.tap(); field.typeText("Toronto")
        app.buttons["Review place"].tap(); app.buttons["Add to chat"].tap()
        let composer = app.descendants(matching:.any).matching(identifier:"composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout:5)); XCTAssertTrue((composer.value as? String)?.contains("Toronto") == true)
        XCTAssertFalse(app.buttons["send"].isEnabled); XCTAssertFalse(app.buttons["stop"].exists)
    }
    func testDriveBrowserOffersFileSelectionWithoutConnectingAnAccount() {
        let app = app(); app.buttons["chat-tools"].tap(); app.buttons["device-drive"].tap()
        XCTAssertTrue(app.buttons["choose-drive-files"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["Connect a folder"].exists)
        XCTAssertTrue(app.buttons["Ask your imported files"].exists)
    }
    func testEmptyWorkspaceOffersProviderConnection() {
        let app = app(); XCTAssertTrue(app.buttons["connectProvider"].waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["reasoning-effort"].exists)
        let field = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(screen.contains(field.frame)); XCTAssertTrue(field.isHittable)
        XCTAssertTrue(app.buttons["tab-Providers"].exists)
        XCTAssertTrue(app.buttons["tab-Chat"].exists)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); capture.name = "Permuse welcome"; capture.lifetime = .keepAlways; add(capture)
    }
    func testSidebarCanOpenLibraryAndReturnToChat() {
        let app = app(); app.buttons["sidebar"].tap()
        XCTAssertTrue(app.buttons["Close sidebar"].waitForExistence(timeout: 3))
        let shot = XCUIScreen.main.screenshot()
        let capture = XCTAttachment(screenshot: shot); capture.name = "Open drawer"; capture.lifetime = .keepAlways; add(capture)
        guard let image = shot.image.cgImage else { return XCTFail("Missing screen capture") }
        // The clear gutter just inside the leading edge must be one surface,
        // including the status-bar and home-indicator regions.
        func sample(_ y: Int) -> [UInt8] {
            guard let pixel = image.cropping(to: CGRect(x: 12, y: y, width: 1, height: 1)) else { return [] }
            var rgba = [UInt8](repeating: 0, count: 4)
            rgba.withUnsafeMutableBytes { bytes in
                let ctx = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                ctx?.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return Array(rgba.prefix(3))
        }
        let surface = sample(image.height / 2)
        XCTAssertTrue(surface.contains { $0 > 12 })
        XCTAssertEqual(sample(12), surface, "Top band differs from drawer")
        XCTAssertEqual(sample(image.height - 13), surface, "Bottom band differs from drawer")
        app.buttons["drawer-library"].tap()
        XCTAssertTrue(app.staticTexts["Conversations"].waitForExistence(timeout: 3))
        app.buttons["tab-Chat"].tap()
        XCTAssertTrue(app.buttons["connectProvider"].waitForExistence(timeout: 3))
    }
    func testProviderEditorShowsAccessibilityLabels() {
        let app = app(); app.buttons["connectProvider"].tap(); app.buttons["tab-Providers"].tap(); app.buttons["addCustom"].tap()
        XCTAssertTrue(app.textFields["name"].waitForExistence(timeout:3)); XCTAssertTrue(app.textFields["base"].exists); XCTAssertTrue(app.secureTextFields["apiKey"].exists); XCTAssertTrue(app.textFields["manualOnSave"].exists)
    }
    func testPresetDiscoveryChatAndReopen() {
        let app = app()
        app.buttons["connectProvider"].tap()
        let preset = app.buttons["addNIM"]
        XCTAssertTrue(preset.waitForExistence(timeout: 8)); preset.tap()
        XCTAssertEqual(app.textFields["base"].value as? String, "https://integrate.api.nvidia.com/v1")
        app.buttons["saveProvider"].tap()
        XCTAssertTrue(app.buttons["provider-NVIDIA NIM"].waitForExistence(timeout: 8))
        app.buttons["tab-Chat"].tap(); app.buttons["route"].tap()
        let search = app.textFields["searchModels"]
        XCTAssertTrue(search.waitForExistence(timeout: 8)); search.tap(); search.typeText("longform")
        let model = app.buttons["model-atelier/longform"]
        XCTAssertTrue(model.waitForExistence(timeout: 8)); model.tap()
        XCTAssertTrue(app.buttons["route"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["route"].label.contains("Longform"))
        let composer = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        composer.tap(); composer.typeText("Release check"); app.buttons["send"].tap()
        let result = app.staticTexts.matching(NSPredicate(format:"label CONTAINS[c] %@", "change your mind")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Permuse fixture conversation"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["sidebar"].tap(); app.buttons["Pin chat"].tap()
        XCTAssertTrue(app.staticTexts["Pinned"].exists)
        let menu = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); menu.name = "Pinned conversation drawer"; menu.lifetime = .keepAlways; add(menu)
        app.terminate(); app.launchArguments = ["-PermuseUITest", "-KeepLibrary"]; app.launch()
        app.buttons["sidebar"].tap()
        XCTAssertTrue(app.buttons["Unpin chat"].waitForExistence(timeout: 3))
        app.buttons["Unpin chat"].tap(); XCTAssertFalse(app.staticTexts["Pinned"].exists)
        let lookup = app.textFields["drawer-search"]
        lookup.tap(); lookup.typeText("unmatchedxyz")
        XCTAssertTrue(app.staticTexts["No matching chats"].exists)
        app.buttons["Clear search"].tap(); lookup.tap(); lookup.typeText("change your mind")
        let match = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "drawer-thread-")).firstMatch
        XCTAssertTrue(match.isHittable); match.tap(); XCTAssertTrue(result.waitForExistence(timeout: 5))
        app.buttons["sidebar"].tap(); app.buttons["drawer-library"].tap()
        let row = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "thread-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8)); row.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 8)); XCTAssertTrue(app.buttons["route"].label.contains("Longform"))
    }
    func testChatShowsFriendlyModelNameAndRestoresReasoningEffort() {
        let app = app(["-MotionFixture"])
        app.buttons["route"].tap()
        let search = app.textFields["searchModels"]
        search.tap(); search.typeText("GPT 6.2 Sol")
        let model = app.buttons["model-gpt-6.2-sol"]
        XCTAssertTrue(model.waitForExistence(timeout: 5))
        XCTAssertTrue(model.label.contains("GPT 6.2 Sol")); model.tap()
        XCTAssertTrue(app.buttons["route"].label.contains("GPT 6.2 Sol"))
        let effort = app.buttons["reasoning-effort"]
        XCTAssertEqual(effort.value as? String, "Auto")
        effort.tap(); app.buttons["High"].tap()
        XCTAssertEqual(effort.value as? String, "High")
        send("Test effort", in: app)
        XCTAssertTrue(app.buttons["Copy reply"].waitForExistence(timeout: 10))
        app.terminate(); app.launchArguments = ["-PermuseUITest", "-KeepLibrary"]; app.launch()
        XCTAssertEqual(effort.value as? String, "High")
        app.buttons["newChat"].tap(); XCTAssertEqual(effort.value as? String, "Auto")
    }
}
