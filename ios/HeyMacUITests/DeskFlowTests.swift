import XCTest

/// Setup, settings and controls of the desk, on the small landscape screen.
final class DeskFlowTests: AppFlow {
    private func checkOpening(_ name: String, scrolls: Bool = false, line: UInt = #line) {
        shot(name)
        let bounds = BezelCheck.safeBounds(app.frame)
        for element in app.buttons.allElementsBoundByIndex + app.staticTexts.allElementsBoundByIndex where element.exists && element.isHittable {
            // Text cut off by a scroll view reports its full size, and so do rows in a form.
            let window = scrolls ? app.scrollViews.allElementsBoundByIndex.map(\.frame).first { $0.intersects(element.frame) } : nil
            let frame = window.map { $0.intersection(element.frame) } ?? (scrolls ? CGRect(origin: CGPoint(x: element.frame.midX, y: element.frame.midY), size: .zero) : element.frame.insetBy(dx: 1, dy: 1))
            XCTAssertTrue(bounds.contains(frame), "\(element.label) outside the opening on \(name): \(element.frame)", line: line)
        }
    }

    func testSetupWithoutKeyOrMicrophone() {
        launch("fresh")
        tap(item("choose-desk"))
        see(item("layout-shell"))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        checkOpening("Desk setup 1 layout")
        tap("Continue")
        see(item("allow"))
        checkOpening("Desk setup 2 privacy")
        tap("Not now")
        see(text("iOS will ask twice"))
        checkOpening("Desk setup 3 microphone")
        tap(item("back"))
        tap(item("allow"))
        see(button("Use the key from my iPhone"))
        checkOpening("Desk setup 4 key")
        tap("Enter a key here")
        see(item("key-claude"))
        checkOpening("Desk setup 5 enter key")
        item("key-claude").tap()
        item("key-claude").typeText("wrong")
        tap(item("save-key"))
        see(item("key-problem"))
        shot("Desk setup 6 key rejected")
        tap(item("back"))
        tap("Later")
        tap("Not now")
        see(item("start"))
        checkOpening("Desk setup 7 ready")
        item("start").tap()
        see(item("face"))
        see(item("error"))
        checkOpening("Desk microphone not asked")
    }

    func testReadyScreenAndFirstHint() {
        launch("fresh,hears", ["HEYMAC_SAY": "Hey Mac|compare two keyboards|what should I cook?"])
        tap(item("choose-desk"))
        tap("Continue")
        tap("Not now")
        tap("Not now")
        see(item("start"))
        checkOpening("Desk setup 8 ready")
        item("start").tap()
        see(item("hint"))
        checkOpening("Desk first standby")
        tap(item("advance"))
        see(text("Listening…"))
        XCTAssertFalse(item("hint").exists)
        checkOpening("Desk listening, first time")
        app.terminate()
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, carefully compare two keyboards"])
        tap(item("advance"))
        see(text("Searching…"))
        checkOpening("Desk searching, first time")
    }

    func testMicrophoneDenied() {
        launch("fresh,deaf")
        tap(item("choose-desk"))
        tap("Continue")
        tap("Not now")
        tap("Continue")
        see(button("Open iPhone Settings"))
        checkOpening("Desk setup microphone denied")
        tap(item("start"))
        see(text("Microphone access is off"))
        checkOpening("Desk microphone denied")
    }

    func testSetupInLargestText() {
        launch("fresh", large: true)
        find(item("choose-desk"))
        item("choose-desk").tap()
        see(item("layout-shell"))
        shot("Desk large text layout")
        find(button("Continue"))
        tap("Continue")
        shot("Desk large text privacy")
        find(item("allow"))
        item("allow").tap()
        find(button("Later"))
        shot("Desk large text key")
        tap("Later")
        find(button("Not now"))
        shot("Desk large text microphone")
        tap("Not now")
        find(item("start"))
        shot("Desk large text ready")
        item("start").tap()
        see(item("face"))
    }

    func testStandLayoutAlwaysShowsControls() {
        launch("fresh,desk,stand", ["HEYMAC_SAY": "Hey Mac, what should I cook?"])
        see(item("settingsButton"))
        see(item("muteButton"))
        shot("Desk stand standby")
        tap(item("advance"))
        see(text("Shakshuka"))
        shot("Desk stand reply")
        XCTAssertTrue(app.frame.contains(item("replyScroll").frame))
        XCTAssertFalse(item("replyScroll").frame.intersects(item("settingsButton").frame))
        XCTAssertFalse(item("replyScroll").frame.intersects(item("muteButton").frame))
        tap(item("muteButton"))
        see(item("unmute"))
        shot("Desk stand muted")
        XCTAssertTrue(item("settingsButton").exists)
    }

    func testControlsAppearBesideTheFaceAndSettingsOpen() {
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, open settings"])
        see(item("face"))
        XCTAssertFalse(item("settingsButton").exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.7)).tap()
        see(item("muteButton"))
        checkOpening("Desk controls")
        item("muteButton").tap()
        see(item("unmute"))
        checkOpening("Desk muted")
        item("settingsButton").tap()
        see(item("row-Claude"))
        checkOpening("Desk settings", scrolls: true)
        tap("Done")
        see(item("unmute"))
        item("unmute").tap()
        tap(item("advance"))
        see(item("row-Claude"))
        for (row, content) in [("Claude", "allow-claude"), ("Voice", "OpenAI voice"), ("Layout", "Layout"), ("Saved area", "area")] {
            find(item("row-" + row))
            item("row-" + row).tap()
            see(item(content))
            checkOpening("Desk settings " + row, scrolls: true)
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    func testTimerCanBeCanceledByTouch() {
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, set a pasta timer for nine minutes"])
        tap(item("advance"))
        see(item("countdown-pasta"))
        tap(item("countdown-pasta"))
        see(item("cancelTimer"))
        checkOpening("Desk timer tapped")
        tap("Keep")
        XCTAssertTrue(item("countdown-pasta").exists)
        tap(item("countdown-pasta"))
        tap(item("cancelTimer"))
        XCTAssertTrue(item("countdown-pasta").waitForNonExistence(timeout: 4))
    }

    func testApprovalNeedsATouchAndNoWorksByVoice() {
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, tidy my notes|yes|no|tidy my notes"])
        tap(item("advance"))
        see(item("approval"))
        checkOpening("Desk approval")
        item("advance").tap()
        XCTAssertTrue(item("approval").exists, "A voice must not approve")
        item("advance").tap()
        see(text("left them alone"))
        let listening = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Listening..."), object: item("face"))
        XCTAssertEqual(XCTWaiter.wait(for: [listening], timeout: 10), .completed)
        item("advance").tap()
        tap(item("allow-once"))
        see(text("12 files renamed"))
    }

    /// Everyday requests work without a key, and explain a permission before iOS asks.
    func testEverydayRequestsWithoutAKey() {
        launch("fresh,desk,noconsent", ["HEYMAC_SAY": "Hey Mac, what's the weather in Helsinki?|Add milk and rye bread to my shopping list|What's on my calendar tomorrow?|What's on my calendar tomorrow?|Remind me to call Aino tomorrow at nine|Remember that I'm allergic to nuts|Good morning|Run the good night shortcut|no"])
        func next(_ part: String, line: UInt = #line) {
            let listening = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Listening..."), object: item("face"))
            _ = XCTWaiter.wait(for: [listening], timeout: 15)
            item("advance").tap()
            see(text(part), line: line)
        }
        tap(item("advance"))
        see(text("Helsinki: snow"))
        checkOpening("Desk weather")
        next("Added milk and rye bread")
        next("Use your calendar?")
        checkOpening("Desk calendar explained")
        tap("Not now")
        see(text("stays yours"))
        next("Use your calendar?")
        tap("Continue")
        see(text("Tomorrow: Dentist"))
        checkOpening("Desk calendar")
        next("Use your reminders?")
        tap("Continue")
        see(text("Remind you: call Aino tomorrow at 9:00"))
        checkOpening("Desk reminder approval")
        tap("Add it")
        see(text("I'll remind you tomorrow"))
        next("you're allergic to nuts")
        next("Call Aino at")
        checkOpening("Desk briefing")
        next("Run the shortcut")
        checkOpening("Desk shortcut approval")
        item("advance").tap()
        see(text("leaving it"))
    }

    func testUndoAndCorrect() {
        launch("fresh,desk,expiring", ["HEYMAC_SAY": "Hey Mac, set a pasta timer for nine minutes|No, fifteen minutes|Undo that|Undo that|Add milk to my shopping list|I meant oat milk|What's on my shopping list?|Open settings"])
        func next(_ part: String, line: UInt = #line) {
            let listening = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Listening..."), object: item("face"))
            _ = XCTWaiter.wait(for: [listening], timeout: 30)
            item("advance").tap()
            see(text(part), line: line)
        }
        tap(item("advance"))
        see(item("countdown-pasta"))
        next("Pasta has 15 minutes left")
        next("Okay, undone")
        XCTAssertFalse(item("countdown-pasta").exists)
        next("Nothing I can undo")
        next("Added milk")
        next("Added oat milk")
        next("On your shopping list: oat milk.")
        next("This app stops opening")
        checkOpening("Desk expiry", scrolls: true)
    }

    func testAlarmRingsAndSnoozes() {
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, wake me on weekdays at 6:30|What alarms do I have?|Cancel all my alarms|Wake me in one minute"])
        func next(_ part: String, line: UInt = #line) {
            let listening = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Listening..."), object: item("face"))
            _ = XCTWaiter.wait(for: [listening], timeout: 20)
            item("advance").tap()
            see(text(part), line: line)
        }
        tap(item("advance"))
        see(text("Alarm set on weekdays at 6:30"))
        checkOpening("Desk alarm set")
        next("One alarm")
        next("Canceled the alarm")
        next("Alarm set at")
        see(text("It's "), 75)
        checkOpening("Desk alarm rings")
        XCTAssertEqual(item("repeatTimer").label, "Snooze")
        item("repeatTimer").tap()
        XCTAssertTrue(item("dismissTimer").waitForNonExistence(timeout: 5))
    }

    func testAlarmList() {
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, wake me on weekdays at 6:15|Open settings"])
        tap(item("advance"))
        see(text("Alarm set on weekdays at 6:15"))
        let listening = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Listening..."), object: item("face"))
        _ = XCTWaiter.wait(for: [listening], timeout: 30)
        item("advance").tap()
        find(item("row-Alarms"))
        item("row-Alarms").tap()
        see(text("on weekdays"))
        checkOpening("Desk alarms", scrolls: true)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete the 6:15'")).firstMatch.tap()
        see(text("No alarms."))
    }

    /// Nobody stops the timer. The desk gives up, and needs its name again before it listens to the room.
    func testNobodyAnswersTheTimer() {
        launch("fresh,desk,impatient", ["HEYMAC_SAY": "Hey Mac, set a tea timer for five seconds|add milk to my shopping list|Hey Mac, what's on my shopping list?"])
        tap(item("advance"))
        see(text("Tea finished"), 20)
        see(text("I rang for 20 minutes and then stopped."), 25)
        shot("Desk gave up ringing")
        // Without the wake phrase, so this isn't for the desk.
        item("advance").tap()
        Thread.sleep(forTimeInterval: 2)
        item("advance").tap()
        see(text("empty"))
    }

    /// Without notifications an alarm still rings in the open app, and the desk says that's all it can do.
    func testAlarmWithoutNotifications() {
        launch("fresh,desk,denied", ["HEYMAC_SAY": "Hey Mac, wake me on weekdays at 6:15"])
        tap(item("advance"))
        see(text("It rings only while I'm open. Notifications are off."))
        shot("Desk alarm without notifications")
    }

    /// At night the face goes dim, and wakes up when someone touches it.
    func testNight() {
        launch("fresh,desk,night", ["HEYMAC_SAY": "Hey Mac, what time is it?"])
        see(item("face"))
        Thread.sleep(forTimeInterval: 3)
        func light() -> Double {
            let pixels = BezelCheck.pixels(XCUIScreen.main.screenshot(), size: app.frame.size)
            return Double(stride(from: 0, to: pixels.count, by: 16).reduce(0) { $0 + Int(pixels[$1]) }) / Double(pixels.count / 16)
        }
        let dim = light()
        shot("Desk night")
        item("advance").tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertGreaterThan(light(), dim * 1.4)
        shot("Desk night awake")
    }

    func testNightSettings() {
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, open settings"])
        tap(item("advance"))
        find(item("row-Night"))
        item("row-Night").tap()
        see(text("Alarms and timers stay loud"))
        checkOpening("Desk night settings", scrolls: true)
        app.switches.firstMatch.switches.firstMatch.tap()
        XCTAssertTrue(app.datePickers.firstMatch.waitForNonExistence(timeout: 3))
    }

    /// Whatever the text size, both answers and the alarm's buttons stay in reach.
    func testDeskInLargestText() {
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, what's the weather in Helsinki?|Remind me to call Aino tomorrow at nine|Run the good night shortcut|Set a pasta timer for two seconds"], large: true)
        func next() {
            let listening = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Listening..."), object: item("face"))
            _ = XCTWaiter.wait(for: [listening], timeout: 20)
            item("advance").tap()
        }
        tap(item("advance"))
        see(text("Helsinki: snow"))
        checkOpening("Desk large text answer", scrolls: true)
        next()
        see(text("Use your reminders?"))
        checkOpening("Desk large text permission", scrolls: true)
        XCTAssertTrue(item("decline").isHittable && item("allow-once").isHittable)
        tap(item("allow-once"))
        see(text("Remind you: call Aino"))
        checkOpening("Desk large text approval", scrolls: true)
        XCTAssertTrue(item("decline").isHittable && item("allow-once").isHittable)
        tap(item("decline"))
        next()
        see(text("Run the shortcut"))
        tap(item("decline"))
        next()
        see(item("dismissTimer"), 15)
        checkOpening("Desk large text alarm", scrolls: true)
        XCTAssertTrue(item("dismissTimer").isHittable && item("repeatTimer").isHittable)
    }

    func testFaceFollowsTheConversation() {
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac|are you offline?|thanks"])
        tap(item("advance"))
        let listening = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Listening..."), object: item("face"))
        XCTAssertEqual(XCTWaiter.wait(for: [listening], timeout: 5), .completed)
        Thread.sleep(forTimeInterval: 0.7)
        shot("Desk face listening")
        item("advance").tap()
        see(item("error"))
        Thread.sleep(forTimeInterval: 0.7)
        shot("Desk face sorry")
        item("advance").tap()
        // A thank you ends the conversation without another word.
        XCTAssertTrue(item("error").waitForNonExistence(timeout: 3))
        XCTAssertEqual(item("face").value as? String, "Standby")
        shot("Desk face wink")
    }

    func testMemoryCanBeSeenAndDeleted() {
        launch("fresh,desk,memories", ["HEYMAC_SAY": "Hey Mac, open settings"])
        tap(item("advance"))
        find(item("row-Memory and lists"))
        item("row-Memory and lists").tap()
        see(text("called Aino"))
        checkOpening("Desk memory", scrolls: true)
        tap("Delete my sister is called Aino")
        XCTAssertTrue(text("called Aino").waitForNonExistence(timeout: 3))
        find(item("forget-everything"))
        item("forget-everything").tap()
        app.alerts.buttons["Forget"].tap()
        see(text("Nothing yet"))
        XCTAssertFalse(text("rye bread").exists)
    }

    func testErrorsOfferAWayOut() {
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, are you offline?|bad key"])
        tap(item("advance"))
        see(item("error"))
        checkOpening("Desk offline")
        tap("Try again")
        see(text("Shakshuka"))
        app.terminate()
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, is this a bad key?"])
        tap(item("advance"))
        see(button("Update key"))
        checkOpening("Desk key rejected")
        tap("Update key")
        see(item("allow-claude"))
        app.terminate()
        launch("fresh,desk,noconsent", ["HEYMAC_SAY": "Hey Mac, what should I cook?|Hey Mac, compare two keyboards and send me both"])
        tap(item("advance"))
        see(button("Set up Claude"))
        checkOpening("Desk no key")
    }

    func testSendingWithoutAPhoneOffersPairing() {
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, compare two keyboards and send me both"])
        tap(item("advance"))
        see(text("No iPhone is paired yet"))
        checkOpening("Desk no phone")
        tap("Pair iPhone")
        // The reason comes before iOS asks. No server is needed.
        see(item("show-code"))
        checkOpening("Desk pairing explained")
        tap(item("show-code"))
        see(item("pairing-code"))
        XCTAssertFalse((item("pairing-code").value as! String).contains("r="))
        checkOpening("Desk pairing code")
        tap("Use a relay")
        see(item("relay-address"))
        checkOpening("Desk relay address")
        item("relay-address").tap()
        item("relay-address").typeText("http://relay.example.com\n")
        see(item("relay-problem"))
    }

    func testDeletingEverythingStartsOver() {
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, open settings"])
        tap(item("advance"))
        see(item("row-Claude"))
        find(item("row-Delete"))
        item("row-Delete").tap()
        see(text("Timers and the saved area"))
        find(item("delete-everything"))
        tap(item("delete-everything"))
        see(app.alerts.firstMatch)
        shot("Desk delete")
        app.alerts.buttons["Delete"].tap()
        see(item("choose-desk"))
    }
}
