import XCTest
import UIKit

@MainActor
final class HeyMacUITests: XCTestCase {
    private let app = XCUIApplication()
    private let idle = "Say \"Hey Mac\""

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func launch(_ scenario: String, large: Bool = false) {
        continueAfterFailure = false
        app.launchEnvironment["HEYMAC_UI_TEST"] = scenario
        if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        }
        app.launch()
        XCTAssertTrue(element("status").waitForExistence(timeout: 10))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
    }

    private func check(_ label: String, panel: [String] = []) {
        XCTAssertTrue(element("status").wait(for: \.label, toEqual: label, timeout: 5))
        let bounds = app.frame.insetBy(dx: -1, dy: -1)
        var frames: [CGRect] = []
        for id in ["status", "face", "mute"] + panel {
            let item = element(id)
            XCTAssertTrue(item.exists, id)
            let frame = item.frame
            XCTAssertFalse(frame.isEmpty, id)
            XCTAssertTrue(bounds.contains(frame), "\(id) outside screen: \(frame)")
            XCTAssertFalse(frames.contains { $0.intersects(frame) }, "\(id) overlaps another element")
            frames.append(frame)
        }
        XCTAssertGreaterThanOrEqual(element("mute").frame.width, 44)
        XCTAssertGreaterThanOrEqual(element("mute").frame.height, 44)
        XCTAssertGreaterThan(element("face").frame.width, app.frame.height * 0.4)
        for id in ["transcript", "replyScroll", "error"] where !panel.contains(id) {
            XCTAssertFalse(element(id).exists, "Unexpected \(id)")
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = label
        shot.lifetime = .keepAlways
        add(shot)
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
        let mic = app.buttons["mute"]
        XCTAssertEqual(mic.label, "Mute microphone")
        mic.tap()
        check("Muted")
        XCTAssertEqual(mic.label, "Unmute microphone")
        mic.tap()
        check(idle)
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
        app.buttons["mute"].tap()
        check("Muted")
        app.buttons["mute"].tap()
        check(idle)
    }

    func testMissingKey() {
        launch("missing")
        check("Ready", panel: ["error"])
        XCTAssertTrue(element("error").label.contains("ANTHROPIC_API_KEY"))
        XCTAssertFalse(app.buttons["mute"].isEnabled)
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
    }
}
