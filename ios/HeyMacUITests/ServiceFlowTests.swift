import XCTest

@MainActor
final class ServiceFlowTests: XCTestCase {
    private let app = XCUIApplication()

    private func item(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func launch(_ scenario: String) {
        continueAfterFailure = false
        BezelCheck.prepare(app)
        app.launchEnvironment["HEYMAC_UI_TEST"] = scenario
        app.launch()
        XCTAssertTrue(item("face").waitForExistence(timeout: 10))
    }

    private func expectValue(_ id: String, _ value: String) {
        let condition = NSPredicate(format: "value == %@", value)
        let match = XCTNSPredicateExpectation(predicate: condition, object: item(id))
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 5), .completed, "\(id) expected \(value)")
        BezelCheck.check(app, shot: XCUIScreen.main.screenshot())
    }

    func testMockDeliveryClarifiesAndSuppressesDuplicates() {
        launch("delivery")
        expectValue("face", "Speaking...")
        XCTAssertTrue(item("response").label.hasSuffix("Pushover accepted the request."))
        app.buttons["advance"].tap()
        XCTAssertTrue(item("response").wait(for: \.label, toEqual: "Which option should I send?", timeout: 5))
        app.buttons["advance"].tap()
        XCTAssertTrue(item("response").wait(for: \.label, toEqual: "I already tried that recently. Check your phone.", timeout: 5))
    }

    func testBranchWithUnknownHoursAndMockDirections() {
        launch("places")
        expectValue("face", "Speaking...")
        XCTAssertEqual(item("response").label, "Tool House, Testikatu 2, Helsinki. Opening hours unverified. Pushover accepted the request.")
    }

    func testTimerWithoutCloudOrAlertPermission() {
        launch("timers")
        expectValue("face", "Speaking...")
        XCTAssertEqual(item("response").label, "Pasta has 9 minutes left. No alert scheduled. Check notification settings.")
    }

    private func checkResearchMode(_ scenario: String, prefix: String = "") {
        launch(scenario)
        expectValue("face", "Speaking...")
        XCTAssertEqual(item("response").label, prefix + "Alpha FI, quieter. Beta FI, longer battery. Pick Alpha for quiet.")
        expectValue("advance", "Pick Alpha for quiet.\nAlpha FI — quieter https://shop.example/a\nBeta FI — longer battery https://shop.example/b")
        app.buttons["advance"].tap()
        XCTAssertTrue(item("response").wait(for: \.label, toEqual: "Beta lasts longer.", timeout: 5))
    }

    func testDeeperRequestResetsAfterResearch() { checkResearchMode("deeper") }
    func testAdviceAfterEvidenceOnlyOnce() { checkResearchMode("assisted") }
    func testAdviceFailureKeepsEvidence() {
        checkResearchMode("adviceError", prefix: "I couldn't get a second opinion. ")
    }

    func testComparisonKeepsSpokenOrderAndExpires() {
        launch("products")
        expectValue("face", "Speaking...")
        XCTAssertEqual(item("response").label, "Alpha FI, quieter. Beta FI, longer battery. Pick Alpha for quiet.")
        expectValue("advance", "Pick Alpha for quiet.\nAlpha FI — quieter https://shop.example/a\nBeta FI — longer battery https://shop.example/b")
        app.buttons["advance"].tap()
        XCTAssertTrue(item("response").wait(for: \.label, toEqual: "Beta lasts longer.", timeout: 5))
        app.buttons["advance"].tap()
        XCTAssertTrue(item("response").wait(for: \.label, toEqual: "Which options?", timeout: 5))
    }

    func testUnknownProductPageCannotBecomeRecommendation() {
        launch("badPage")
        expectValue("face", "Listening...")
        XCTAssertEqual(item("error").label, "Invalid response from API")
        XCTAssertFalse(item("replyScroll").exists)
    }

    func testLocalSpeechIgnoresEchoThenAcceptsInterruption() {
        launch("local")
        expectValue("face", "Speaking...")
        app.buttons["advance"].tap()
        expectValue("advance", "echo")
        expectValue("face", "Speaking...")
        app.buttons["advance"].tap()
        expectValue("face", "Thinking...")
        XCTAssertEqual(item("transcript").label, "What about tomorrow?")
        XCTAssertFalse(item("replyScroll").exists)
    }

    func testCloudSpeechIgnoresInputUntilPlaybackStops() {
        launch("cloud")
        expectValue("face", "Speaking...")
        app.buttons["advance"].tap()
        expectValue("advance", "echo")
        app.buttons["advance"].tap()
        expectValue("advance", "interrupt")
        expectValue("face", "Speaking...")
        item("face").press(forDuration: 2.3)
        expectValue("face", "Muted")
        XCTAssertFalse(item("replyScroll").exists)
    }

    func testDisconnectedRequestShowsErrorAndResumesListening() {
        launch("offline")
        XCTAssertTrue(item("error").waitForExistence(timeout: 5))
        XCTAssertFalse(item("error").label.isEmpty)
        expectValue("face", "Listening...")
        XCTAssertFalse(item("replyScroll").exists)
        XCTAssertFalse(item("transcript").exists)
    }

    func testRetryClearsNetworkError() {
        launch("offline")
        XCTAssertTrue(item("error").waitForExistence(timeout: 5))
        app.buttons["advance"].tap()
        expectValue("face", "Speaking...")
        XCTAssertEqual(item("response").label, "Back online.")
        XCTAssertFalse(item("error").exists)
    }

    func testEmptyReplyReturnsToListeningWithoutSpeaking() {
        launch("empty")
        XCTAssertTrue(item("error").waitForExistence(timeout: 5))
        expectValue("face", "Listening...")
        XCTAssertFalse(item("replyScroll").exists)
    }

    func testPartialReplyAppearsBeforeSpeech() {
        launch("partial")
        XCTAssertTrue(item("response").wait(for: \.label, toEqual: "Sunny", timeout: 5))
        expectValue("face", "Thinking...")
        XCTAssertEqual(item("transcript").label, "What is the weather?")
        app.buttons["advance"].tap()
        expectValue("face", "Speaking...")
        XCTAssertEqual(item("response").label, "Sunny in Helsinki.")
        XCTAssertFalse(item("error").exists)
    }

    func testLateToolResultCannotRestoreMutedConversation() {
        launch("late")
        expectValue("face", "Searching...")
        item("face").press(forDuration: 2.3)
        expectValue("face", "Muted")
        app.buttons["advance"].tap()
        // The delayed search must unwind before another provider round.
        expectValue("advance", "cancelled")
        expectValue("face", "Muted")
        for id in ["transcript", "replyScroll", "error"] {
            XCTAssertFalse(item(id).exists, id)
        }
    }
}
