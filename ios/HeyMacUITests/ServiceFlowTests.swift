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

    func testDisconnectedRequestShowsErrorAndResumesListening() {
        launch("offline")
        XCTAssertTrue(item("error").waitForExistence(timeout: 5))
        XCTAssertFalse(item("error").label.isEmpty)
        expectValue("face", "Listening...")
        XCTAssertFalse(item("replyScroll").exists)
        XCTAssertFalse(item("transcript").exists)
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
        // Wait for the actual stale result to reach the view model before checking.
        expectValue("advance", "Clear skies.")
        expectValue("face", "Muted")
        for id in ["transcript", "replyScroll", "error"] {
            XCTAssertFalse(item(id).exists, id)
        }
    }
}
