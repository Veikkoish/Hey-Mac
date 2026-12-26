import XCTest

/// Setup, settings and controls of the desk, on the small landscape screen.
final class DeskFlowTests: AppFlow {
    private func checkOpening(_ name: String, scrolls: Bool = false, line: UInt = #line) {
        shot(name)
        let bounds = BezelCheck.safeBounds(app.frame)
        for element in app.buttons.allElementsBoundByIndex + app.staticTexts.allElementsBoundByIndex where element.exists && element.isHittable {
            // Rows cut off by a scrolling form report their full size.
            let frame = scrolls ? CGRect(origin: CGPoint(x: element.frame.midX, y: element.frame.midY), size: .zero) : element.frame.insetBy(dx: 1, dy: 1)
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
        see(button("Use the key from my iPhone (needs a relay server)"))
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
        // No relay is set in a fresh install.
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
