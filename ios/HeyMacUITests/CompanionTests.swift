import XCTest

/// The everyday iPhone. Runs on a current iPhone, skipped on the desk's Xs.
final class CompanionTests: AppFlow {
    override func setUp() async throws {
// iPhone 11,2 is the Xs.
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone11,2", "Runs on a current iPhone")
    }

    /// iOS asks before it hands a custom link to an app.
    private func openLink(_ url: URL) {
        XCUIDevice.shared.system.open(url)
        let open = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if open.waitForExistence(timeout: 5) { open.tap() }
    }

    private func ask(_ text: String) {
        tap(item("composer"))
        item("composer").typeText(text)
        tap(item("send"))
    }

    func testFirstRunWithoutKeyStillFindsPlaces() {
        launch("fresh")
        see(item("choose-companion"))
        shot("Role")
        item("choose-companion").tap()
        see(item("allow"))
        shot("Companion setup 1 privacy")
        checkTargets()
        tap("Not now")
        see(button("No, just chat here"))
        shot("Companion setup 3 second iPhone")
        tap("No, just chat here")
        see(text("What do you need?"))
        shot("Chats empty")
        tap("Find cafés in Helsinki")
        tap(item("send"))
        see(text("Kahvila Testi"))
        ask("Which one is quieter?")
        see(item("problem"))
        shot("Chat no Claude")
        tap("Connect Claude")
        see(item("allow-claude"))
    }

    func testFirstRunWithKeyAndPairingScreens() {
        launch("fresh")
        tap(item("choose-companion"))
        tap(item("allow"))
        see(item("key-claude"))
        shot("Companion setup 2 key")
        checkTargets()
        item("key-claude").tap()
        item("key-claude").typeText("wrong")
        tap(item("save-key"))
        see(item("key-problem"))
        shot("Companion key rejected")
        item("key-claude").tap()
        item("key-claude").typeText("test-key")
        tap(item("save-key"))
        tap("Yes, pair it")
        see(text("Scan the desk's code"))
        shot("Companion setup 4 scan")
        checkTargets()
        tap("Skip")
        see(text("What do you need?"))
    }

    func testListsInTheShop() {
        launch("fresh,companion,memories")
        tap(app.tabBars.buttons["Lists"])
        see(button("rye bread"))
        shot("Lists")
        checkTargets()
        tap("rye bread")
        XCTAssertEqual(button("rye bread").value as? String, "Done")
        tap("milk")
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(button("milk").value as? String, "Done")
        shot("Lists ticked")
        tap("milk")
        XCTAssertEqual(button("milk").value as? String, "Not done")
        item("add-shopping").tap()
        item("add-shopping").typeText("tomatoes, basil\n")
        see(button("basil"))
        tap("New list")
        app.alerts.textFields.firstMatch.typeText("packing")
        app.alerts.buttons["Create"].tap()
        tap(item("add-packing"))
        item("add-packing").typeText("socks\n")
        see(button("socks"))
        shot("Lists two")
    }

    func testThingsToSayAndExpiry() {
        launch("fresh,companion,expiring")
        tap(app.tabBars.buttons["Settings"])
        see(text("This app stops opening"))
        shot("Expiry")
        tap("Things to say")
        see(text("Wake me on weekdays"))
        shot("Things to say")
    }

    func testPairingWithoutTheCamera() {
        launch("fresh,companion,camera-ask")
        tap(app.tabBars.buttons["Settings"])
        tap("Pair desk iPhone")
        see(text("No pictures are taken"))
        shot("Camera explained")
        app.terminate()
        launch("companion,camera-denied")
        tap(app.tabBars.buttons["Settings"])
        tap("Pair desk iPhone")
        see(text("Camera access is off"))
        see(button("Open iPhone Settings"))
        XCTAssertTrue(text("Share code").exists)
        shot("Camera denied")
        checkTargets()
        tap("Cancel")
        see(button("Pair desk iPhone"))
    }

    func testChatStreamsAndIsKept() {
        launch("fresh,companion")
        ask("What can I cook with eggs?")
        see(text("Answer 1."))
        ask("And without eggs?")
        see(text("Answer 2."))
        shot("Chat")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        see(text("What can I cook with eggs?"))
        app.terminate()
        launch("companion")
        tap(text("What can I cook with eggs?"))
        see(text("Answer 2."))
        ask("One more?")
        see(text("Answer 3."))
        tap("Chat options")
        tap("Rename")
        see(app.alerts.firstMatch)
        app.alerts.textFields.firstMatch.typeText(" Renamed")
        app.alerts.buttons["Save"].tap()
        see(text("Renamed"))
        tap("Chat options")
        tap("Delete chat")
        app.alerts.buttons["Delete"].tap()
        see(text("What do you need?"))
    }

    func testComparisonLinksApprovalAndStop() {
        launch("fresh,companion")
        ask("Compare two quiet keyboards")
        see(text("shop.example"))
        shot("Chat links")
        ask("Tidy my notes")
        see(item("allow-once"))
        shot("Chat approval")
        tap("Don't allow")
        see(text("left them alone"))
        ask("Answer slowly")
        see(item("partial"))
        shot("Chat streaming")
        tap("Stop")
        see(button("Send"))
        XCTAssertTrue(text("Still thinking").exists)
    }

    func testEverydayRequestsWithoutAKey() {
        launch("fresh,companion,noconsent")
        ask("What's the weather in Helsinki?")
        see(text("Helsinki: snow"))
        ask("Remind me to call Aino")
        see(text("Use your reminders?"))
        shot("Chat permission explained")
        tap("Continue")
        see(text("Remind you: call Aino?"))
        see(text("No time set."))
        tap("Add it")
        see(text("no time set: call Aino."))
        ask("Remember that I'm allergic to nuts")
        see(text("you're allergic to nuts"))
        shot("Chat everyday")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap(app.tabBars.buttons["Settings"])
        tap(text("Memory and lists"))
        see(text("I'm allergic to nuts"))
        shot("Memory")
    }

    func testErrorsKeepTheQuestion() {
        launch("fresh,companion")
        for (question, title, name) in [("Am I offline", "You're offline", "Chat offline"), ("bad key", "rejected the key", "Chat key rejected"),
                                        ("credit", "out of credit", "Chat no credit"), ("busy", "Claude is busy", "Chat busy")] {
            ask(question)
            see(text(title))
            shot(name)
            if app.buttons["Try again"].exists {
                tap("Try again")
                see(text("Shakshuka"))
            }
        }
        shot("Chat not answered")
        // The rejected-key question had no retry of its own. It can still be asked.
        for _ in 0..<4 where !button("Not answered · Ask again").exists { app.swipeDown() }
        tap("Not answered · Ask again")
        see(text("rejected the key"))
    }

    func testSearchInboxAndSettings() {
        launch("fresh,companion,chats,inbox")
        see(text("Spinach dinner"))
        shot("Chats")
        checkTargets()
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("landlord")
        see(text("Reply to the landlord"))
        XCTAssertTrue(text("Spinach dinner").waitForNonExistence(timeout: 3))
        app.terminate()
        launch("companion")
        tap(app.tabBars.buttons["From desk"])
        see(text("Alpha 75 and Beta Low"))
        shot("From desk unpaired")
        tap(app.tabBars.buttons["Settings"])
        see(text("Everyday iPhone"))
        shot("Settings")
        for page in ["Web search", "Privacy", "About"] {
            tap(text(page))
            see(app.navigationBars[page])
            shot("Settings " + page)
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        tap(text("Everyday iPhone"))
        tap(item("role-desk"))
        see(app.alerts.firstMatch)
        shot("Change role")
        app.alerts.buttons["Cancel"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap("Delete my data")
        shot("Delete")
        tap(item("delete-everything"))
        app.alerts.buttons["Delete"].tap()
        see(item("choose-companion"))
        app.terminate()
        launch("")
        see(item("choose-companion"))
    }

    func testEmptyInboxAndPairingLink() {
        launch("fresh,companion")
        tap(app.tabBars.buttons["From desk"])
        see(text("No desk iPhone yet"))
        shot("From desk empty")
        let key = String(repeating: "A", count: 42) + "E"
        let url = URL(string: "heymac://pair?v=1&r=http://localhost:9&m=\(String(repeating: "m", count: 22))&k=\(key)&s=\(key)&n=Kitchen%20desk")!
        openLink(url)
        see(text("Pair with “Kitchen desk”?"))
        shot("Pairing link")
        tap(item("confirm-pair"))
        see(item("pair-problem"), 20)
        shot("Pairing relay not reachable")
        tap("Cancel")
        see(text("No desk iPhone yet"))
        openLink(URL(string: url.absoluteString.replacingOccurrences(of: "v=1&r=http://localhost:9", with: "v=2"))!)
        see(text("Keep both iPhones on the same Wi-Fi"))
        shot("Pairing link, same Wi-Fi")
        tap(item("confirm-pair"))
        see(text("Can't find your desk"), 30)
        shot("Pairing desk not found")
        tap("Cancel")
        // The same link while the app isn't running.
        app.terminate()
        openLink(url)
        see(text("Pair with “Kitchen desk”?"))
    }

    func testLargestText() {
        launch("fresh,companion,chats,inbox", large: true)
        see(text("Spinach dinner"))
        shot("Large text chats")
        tap(app.tabBars.buttons["From desk"])
        shot("Large text inbox")
        app.terminate()
        launch("fresh", large: true)
        tap(item("choose-companion"))
        see(item("allow"))
        find(item("allow"))
        shot("Large text privacy")
    }
}
