import XCTest

/// Two phones, directly or through a real relay. Started by test-pair.sh, which runs each test on
/// its own simulator. They take turns through files in a shared folder.
final class PairingTests: AppFlow {
    private var folder: URL!
    private let environment = ProcessInfo.processInfo.environment
    /// Empty when the phones talk directly.
    private var relay: String { environment["PAIR_RELAY"] ?? "" }

    override func setUp() async throws {
        guard let path = environment["PAIR_DIR"] else { throw XCTSkip("Run ./test-pair.sh") }
        folder = URL(fileURLWithPath: path)
    }

    private func signal(_ name: String, _ text: String = "") {
        try! text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    @discardableResult
    private func wait(_ name: String, _ seconds: TimeInterval = 90, line: UInt = #line) -> String {
        let file = folder.appendingPathComponent(name), end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let text = try? String(contentsOf: file, encoding: .utf8) { return text }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail("Waited for \(name)", line: line)
        return ""
    }

    func testDesk() {
        launch("fresh,desk,expired,explained", ["HEYMAC_RELAY": relay, "HEYMAC_SAY": "Hey Mac, pair my iPhone"])
        tap(item("advance"))
        see(button("New code"), 15)
        shot("Desk code expired")
        app.terminate()
        let timer = "Hey Mac, set a %@ timer for three seconds"
        launch("fresh", ["HEYMAC_RELAY": relay,
                         "HEYMAC_SAY": ["Hey Mac, compare two keyboards and send me both", "Add oat milk to my shopping list", String(format: timer, "tea"),
                                        String(format: timer, "pasta"), String(format: timer, "rice")].joined(separator: "|")])
        tap(item("choose-desk"))
        tap("Continue")
        tap(item("allow"))
        tap("Use the key from my iPhone")
        if relay.isEmpty { shot("Desk pairing explained"); tap(item("show-code")) }
        let code = item("pairing-code")
        see(code, 15)
        shot("Desk pairing code")
        signal("code", code.value as! String)
        see(item("key-answer"), 90)
        shot("Desk waiting for key")
        see(text("Claude is connected"), 60)
        shot("Desk paired")
        tap(item("pairing-done"))
        tap("Not now")
        tap(item("start"))
        tap(item("advance"))
        see(text("on its way to your phone"), 15)
        shot("Desk sent")
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Listening..."), object: item("face"))
        _ = XCTWaiter.wait(for: [ready], timeout: 20)
        item("advance").tap()
        see(text("Added oat milk"), 15)
        ring()
        wait("background")
        ring()
        signal("rang")
        wait(relay.isEmpty ? "back" : "relay-down")
        ring()
        signal("queued")
        wait("unpaired")
        // The first tap beside the face ends the open chat, the next shows the controls.
        let beside = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.7))
        beside.tap()
        if !item("settingsButton").waitForExistence(timeout: 3) { beside.tap() }
        tap(item("settingsButton"))
        see(text("ended the pairing"), 15)
        see(app.buttons.matching(NSPredicate(format: "label == %@", "Claude, No key")).firstMatch)
        shot("Desk unpaired by phone")
    }

    /// Sets the next timer and lets it finish.
    private func ring() {
        let listening = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Listening..."), object: item("face"))
        XCTAssertEqual(XCTWaiter.wait(for: [listening], timeout: 20), .completed)
        item("advance").tap()
        see(item("dismissTimer"), 15)
        shot("Desk alarm")
        item("dismissTimer").tap()
        XCTAssertTrue(item("dismissTimer").waitForNonExistence(timeout: 5))
    }

    func testPhone() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        launch("fresh")
        tap(item("choose-companion"))
        tap(item("allow"))
        tap(item("key-claude"))
        item("key-claude").typeText("test-key")
        tap(item("save-key"))
        tap("Yes, pair it")
        see(text("Scan the desk's code"))
        XCUIDevice.shared.system.open(URL(string: wait("code"))!)
        if springboard.buttons["Open"].waitForExistence(timeout: 5) { springboard.buttons["Open"].tap() }
        tap(item("confirm-pair"))
        see(item("share-key"), 20)
        shot("Paired, share key")
        // Give the desk time to show that it waits for this answer.
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        item("share-key").tap()
        // Only a relay can wake a closed app, so only then is it worth asking.
        if !relay.isEmpty {
            see(button("Turn on notifications"))
            shot("Companion setup 6 notifications")
            tap("Turn on notifications")
            tap(springboard.buttons["Allow"])
        }
        tap(app.tabBars.buttons["From desk"])
        see(text("shop.example"), 40)
        see(text("Tea timer finished"), 40)
        see(text("Connected"))
        shot("From desk")
        // Said at the desk, ticked off in the shop.
        tap(app.tabBars.buttons["Lists"])
        see(button("oat milk"), 20)
        shot("Shared list")
        tap("oat milk")
        XCTAssertEqual(button("oat milk").value as? String, "Done")
        tap(app.tabBars.buttons["From desk"])

        if relay.isEmpty {
            XCTAssertFalse(text("Know when something arrives").exists)
            // Away for a while. The desk keeps what it couldn't deliver.
            XCUIDevice.shared.press(.home)
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            signal("background")
            wait("rang")
            app.activate()
            see(text("Pasta timer finished"), 30)
            signal("back")
            see(text("Rice timer finished"), 60)
        } else { pushAndOutage(springboard) }

        tap(app.tabBars.buttons["Settings"])
        shot("Settings paired")
        tap(text("Paired"))
        see(button("Unpair"))
        shot("Paired desk")
        tap("Unpair")
        app.alerts.buttons["Unpair"].tap()
        see(button("Pair desk"), 15)
        signal("unpaired")
        tap(app.tabBars.buttons["From desk"])
        see(text("Rice timer finished"))
    }

    private func pushAndOutage(_ springboard: XCUIApplication) {
        // Closed app: the relay asks for a push, the script hands the mock to the simulator.
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        signal("background")
        let banner = springboard.otherElements.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'timer'")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 60))
        // Let it finish sliding in.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("Notification")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.11)).tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        see(text("Pasta timer finished"), 20)

        signal("stop-relay")
        wait("relay-down")
        see(text("Relay not reachable"), 40)
        shot("From desk relay down")
        wait("queued")
        signal("start-relay")
        see(text("Rice timer finished"), 60)
    }
}
