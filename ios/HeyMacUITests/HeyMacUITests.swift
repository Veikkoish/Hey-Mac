import XCTest
import UIKit

@MainActor
final class HeyMacUITests: XCTestCase {
    private let app = XCUIApplication()
    private var recording = false

    private func stopClip() {
        if recording { print("HEYMAC_CLIP end \(Date().timeIntervalSince1970)") }
        recording = false
    }

    override func tearDown() {
        MainActor.assumeIsolated { stopClip() }
        super.tearDown()
    }
    private let idle = "Standby"

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func launch(_ scenario: String, test: String = #function, large: Bool = false) {
        continueAfterFailure = false
        BezelCheck.prepare(app)
        app.launchEnvironment["HEYMAC_UI_TEST"] = scenario
        if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        }
        stopClip()
        app.launch()
        XCTAssertTrue(element("face").waitForExistence(timeout: 10))
        recording = true
        let method = name.components(separatedBy: " ").last?.filter { $0.isLetter || $0.isNumber } ?? test
        print("HEYMAC_CLIP begin \(Date().timeIntervalSince1970) \(method) \(scenario)")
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

    func testMeteredMouthOpensAndReturnsToSmile() async throws {
        launch("reply")
        check("Speaking...", panel: ["transcript", "replyScroll"])
        let screen = app.frame.size
        let face = element("face").frame
        func smilePixels(_ shot: XCUIScreenshot) -> Int {
            let rgba = BezelCheck.pixels(shot, size: screen)
            var count = 0
            for y in Int(face.midY)..<Int(face.maxY) {
                for x in Int(face.minX)..<Int(face.maxX) {
                    if rgba[4 * (y * Int(screen.width) + x)] > 240 { count += 1 }
                }
            }
            return count
        }
        let resting = smilePixels(XCUIScreen.main.screenshot())
        stopClip()
        app.terminate()
        launch("meter")
        var opened = false
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let shot = XCUIScreen.main.screenshot()
            let pixels = smilePixels(shot)
            if !opened && pixels > resting + 600 {
                BezelCheck.check(app, shot: shot)
                opened = true
            } else if opened && abs(pixels - resting) < 30 {
                return
            }
            try await Task.sleep(for: .milliseconds(120))
        }
        XCTFail(opened ? "Smile did not settle" : "No mouth opening during tone")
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

        stopClip()
        app.terminate()
        launch("still")
        check(idle)
        let still = try capture()
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertEqual(still, try capture())
    }

    func testThinkingEyesKeepNormalSpacing() throws {
        // Sample the outside edges of both white rings through the eye center.
        func edges(_ scenario: String) throws -> (CGFloat, CGFloat) {
            launch(scenario)
            check(["wake": "Listening...", "question": "Thinking..."][scenario] ?? idle, panel: scenario == "question" ? ["transcript"] : [])
            let face = element("face").frame
            let pixels = BezelCheck.pixels(XCUIScreen.main.screenshot(), size: app.frame.size)
            let y = Int(face.minY + face.height * 244 / 600)
            let ring = (Int(face.minX)..<Int(face.maxX)).filter { x in
                let index = 4 * (y * Int(app.frame.width) + x)
                return pixels[index] > 230 && pixels[index + 1] > 230 && pixels[index + 2] > 230
            }
            let scale = 600 / face.width
            return (CGFloat(try XCTUnwrap(ring.first)) * scale, CGFloat(try XCTUnwrap(ring.last)) * scale)
        }

        let normal = try edges("still")
        let middle = try edges("midpoint")
        let thinking = try edges("question")
        for pose in [middle, thinking] {
            XCTAssertEqual(pose.0, normal.0, accuracy: 3)
            XCTAssertEqual(pose.1, normal.1, accuracy: 3)
            XCTAssertEqual(pose.1 - pose.0, normal.1 - normal.0, accuracy: 3)
        }
        // Listening opens the eyes a little, evenly to both sides.
        let listening = try edges("wake")
        XCTAssertEqual(normal.0 - listening.0, 6.5, accuracy: 3)
        XCTAssertEqual(listening.1 - normal.1, 6.5, accuracy: 3)
    }

    func testConversation() {
        // At the center of the artwork the smile sits near y=464, the listening
        // mouth near y=431 and the questioning mouth near y=388.
        enum Mouth { case smiling, listening, thinking }
        func checkMouth(_ expected: Mouth, line: UInt = #line) {
            let face = element("face").frame
            let screen = app.frame.size
            let pixels = BezelCheck.pixels(XCUIScreen.main.screenshot(), size: screen)
            let x = Int(face.midX)
            let rows = (350...510).filter { row in
                let y = Int(face.minY + face.height * CGFloat(row) / 600)
                return pixels[4 * (y * Int(screen.width) + x)] > 230
            }
            XCTAssertFalse(rows.isEmpty, line: line)
            let lowest = rows.max() ?? 0
            XCTAssertEqual(lowest > 455 ? .smiling : lowest > 415 ? .listening : Mouth.thinking, expected, line: line)
        }

        launch("flow")
        check(idle)
        let center = element("face").frame.midX
        XCTAssertEqual(center, app.frame.midX, accuracy: 5)
        let next = app.buttons["advance"]
        next.tap()
        check("Listening...")
        checkMouth(.listening)
        XCTAssertEqual(element("face").frame.midX, center, accuracy: 5)
        next.tap()
        check("Thinking...", panel: ["transcript"])
        checkMouth(.thinking)
        XCTAssertLessThan(element("face").frame.midX, center - 40)
        XCTAssertEqual(element("transcript").label, "What is the weather?")
        next.tap()
        check("Searching...", panel: ["transcript"])
        checkMouth(.thinking)
        next.tap()
        check("Speaking...", panel: ["transcript", "replyScroll"])
        checkMouth(.smiling)
        XCTAssertEqual(element("response").label, "Sunny in Helsinki.")
        next.tap()
        check("Listening...", panel: ["replyScroll"])
        checkMouth(.listening)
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

    private func checkCanceled() {
        let notice = element("cancellation")
        XCTAssertTrue(notice.waitForExistence(timeout: 2))
        XCTAssertEqual(notice.label, "Chat canceled")
        XCTAssertTrue(BezelCheck.safeBounds(app.frame).contains(notice.frame))
        let capture = XCUIScreen.main.screenshot()
        BezelCheck.check(app, shot: capture)
        let shot = XCTAttachment(screenshot: capture)
        shot.name = "Chat canceled"
        shot.lifetime = .keepAlways
        add(shot)
        check(idle)
        XCTAssertTrue(notice.waitForNonExistence(timeout: 3))
    }

    func testDoubleTapWakesOnceThenFaceCancels() {
        launch("idle")
        element("face").doubleTap()
        check("Listening...")
        element("face").tap()
        checkCanceled()
        element("face").tap()
        check("Listening...")
    }

    func testBackgroundTapCancelsFollowUpAndClearsReply() {
        launch("flow")
        for _ in 0..<5 { app.buttons["advance"].tap() }
        check("Listening...", panel: ["replyScroll"])
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.84, dy: 0.68)).tap()
        checkCanceled()
    }

    func testVoiceCommandCancelsLocally() {
        for phrase in ["Idle.", "Back to idle!", "Go rest", "Hey Mac, GO back to idling!"] {
            app.launchEnvironment["HEYMAC_TEST_COMMAND"] = phrase
            launch("voiceCancel")
            check("Listening...")
            app.buttons["advance"].tap()
            checkCanceled()
        }
    }

    func testMentioningIdleInAQuestionDoesNotCancel() {
        launch("mentionIdle")
        app.buttons["advance"].tap()
        check("Thinking...", panel: ["transcript"])
        XCTAssertEqual(element("transcript").label, "When will the engine go back to idle?")
        XCTAssertFalse(element("cancellation").exists)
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
        check("Listening...", panel: ["error"])
        XCTAssertTrue(element("error").label.contains("I need a Claude key"))
    }

    func testDeniedPermission() {
        launch("denied")
        check("Ready", panel: ["error"])
        XCTAssertEqual(element("error").label, "I can't hear you. Microphone access is off.")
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
