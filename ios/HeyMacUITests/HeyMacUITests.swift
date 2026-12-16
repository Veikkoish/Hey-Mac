import XCTest
import UIKit

@MainActor
final class HeyMacUITests: XCTestCase {
    private let app = XCUIApplication()
    private let idle = "Standby"

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func launch(_ scenario: String, large: Bool = false) {
        continueAfterFailure = false
        BezelCheck.prepare(app)
        app.launchEnvironment["HEYMAC_UI_TEST"] = scenario
        if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        }
        app.launch()
        XCTAssertTrue(element("face").waitForExistence(timeout: 10))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
    }

    private func check(_ label: String, panel: [String] = []) {
        let state = NSPredicate(format: "value == %@", label)
        let match = XCTNSPredicateExpectation(predicate: state, object: element("face"))
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 5), .completed, label)
        let bounds = BezelCheck.safeBounds(app.frame)
        var frames: [CGRect] = []
        let extra = label == "Muted" ? ["unmute"] : []
        for id in ["face"] + panel + extra {
            let item = element(id)
            XCTAssertTrue(item.exists, id)
            let frame = item.frame
            XCTAssertFalse(frame.isEmpty, id)
            XCTAssertTrue(bounds.contains(frame), "\(id) outside screen: \(frame)")
            XCTAssertFalse(frames.contains { $0.intersects(frame) }, "\(id) overlaps another element")
            frames.append(frame)
        }
        XCTAssertFalse(element("mute").exists)
        XCTAssertFalse(element("status").exists)
        XCTAssertEqual(element("unmute").exists, label == "Muted")
        XCTAssertGreaterThan(element("face").frame.width, app.frame.height * 0.4)
        for id in ["transcript", "replyScroll", "error"] where !panel.contains(id) {
            XCTAssertFalse(element(id).exists, "Unexpected \(id)")
        }
        let capture = XCUIScreen.main.screenshot()
        let shot = XCTAttachment(screenshot: capture)
        shot.name = label
        shot.lifetime = .keepAlways
        add(shot)
        BezelCheck.check(app, shot: capture)
    }

    func testIdleFaceMovesAndRespectsReduceMotion() async throws {
        launch("idle")
        check(idle)
        // The raw screen can be portrait-backed in landscape. A centered
        // square captures the eyes and smile in either orientation.
        func capture() throws -> Data {
            let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
            let side = min(image.width, image.height) / 2
            let rect = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2,
                              width: side, height: side)
            let center = try XCTUnwrap(image.cropping(to: rect))
            return try XCTUnwrap(UIImage(cgImage: center).pngData())
        }
        let first = try capture()
        try await Task.sleep(for: .milliseconds(750))
        let second = try capture()
        if first == second {
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertNotEqual(first, try capture())
        }

        app.terminate()
        launch("still")
        check(idle)
        let still = try capture()
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertEqual(still, try capture())
    }

    func testConversation() {
        launch("flow")
        check(idle)
        let center = element("face").frame.midX
        XCTAssertEqual(center, app.frame.midX, accuracy: 5)
        let next = app.buttons["advance"]
        next.tap()
        check("Listening...")
        XCTAssertEqual(element("face").frame.midX, center, accuracy: 5)
        next.tap()
        check("Thinking...", panel: ["transcript"])
        XCTAssertLessThan(element("face").frame.midX, center - 40)
        XCTAssertEqual(element("transcript").label, "What is the weather?")
        next.tap()
        check("Searching...", panel: ["transcript"])
        next.tap()
        check("Speaking...", panel: ["transcript", "replyScroll"])
        XCTAssertEqual(element("response").label, "Sunny in Helsinki.")
        next.tap()
        check("Listening...", panel: ["replyScroll"])
        next.tap()
        check(idle)
        XCTAssertEqual(element("face").frame.midX, center, accuracy: 5)
    }

    func testMuteClearsConversationAndUnmuteRestartsListening() {
        launch("reply")
        check("Speaking...", panel: ["transcript", "replyScroll"])
        element("face").press(forDuration: 2.3)
        check("Muted")
        let button = app.buttons["unmute"]
        XCTAssertEqual(button.label, "Muted · Tap to unmute")
        XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        XCTAssertLessThan(button.frame.minY - element("face").frame.maxY, 14)
        XCTAssertGreaterThan(element("face").frame.minY, app.frame.height * 0.16)
        element("face").tap()
        check("Muted")
        app.buttons["unmute"].tap()
        check(idle)
    }

    func testTapWakesWithoutKeyword() {
        launch("idle")
        check(idle)
        XCTAssertEqual(app.staticTexts.count, 0)
        element("face").tap()
        check("Listening...")
    }

    func testBackgroundTapAndHoldInStandby() {
        launch("idle")
        let backdrop = app.coordinate(withNormalizedOffset: CGVector(dx: 0.84, dy: 0.68))
        backdrop.tap()
        check(idle)
        backdrop.press(forDuration: 2.3)
        check("Muted")
        app.buttons["unmute"].tap()
        check(idle)
    }

    func testShortHoldDoesNotMute() {
        launch("idle")
        element("face").press(forDuration: 1.4)
        XCTAssertNotEqual(element("face").value as? String, "Muted")
        XCTAssertFalse(element("unmute").exists)
    }

    func testSimilarNameDoesNotWakeAssistant() {
        launch("ambient")
        check(idle)
    }

    func testWakeAndQuestionInOneBreath() {
        launch("combined")
        check("Thinking...", panel: ["transcript"])
        XCTAssertEqual(element("transcript").label, "What time is it?")
    }

    func testMuteDuringSearch() {
        launch("search")
        check("Searching...", panel: ["transcript"])
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.22)).press(forDuration: 2.3)
        check("Muted")
        app.buttons["unmute"].tap()
        check(idle)
    }

    func testMissingKey() {
        launch("missing")
        check("Ready", panel: ["error"])
        XCTAssertTrue(element("error").label.contains("ANTHROPIC_API_KEY"))
        element("face").tap()
        check("Ready", panel: ["error"])
    }

    func testDeniedPermission() {
        launch("denied")
        check("Ready", panel: ["error"])
        XCTAssertEqual(element("error").label, "Microphone permission denied")
    }

    func testLongAnswerScrollsWithLargeText() {
        launch("long", large: true)
        check("Speaking...", panel: ["transcript", "replyScroll"])
        let answer = element("response")
        XCTAssertTrue(answer.label.hasSuffix("End of forecast."))
        let before = answer.frame.minY
        element("replyScroll").swipeUp()
        XCTAssertLessThan(answer.frame.minY, before)
        check("Speaking...", panel: ["transcript", "replyScroll"])
        element("replyScroll").press(forDuration: 2.3)
        check("Muted")
        element("face").press(forDuration: 2.3)
        check("Muted")
        app.buttons["unmute"].tap()
        check(idle)
    }
}
