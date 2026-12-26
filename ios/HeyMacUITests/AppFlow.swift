import XCTest

/// Helpers for the tests that run the whole app with a scripted brain.
@MainActor
class AppFlow: XCTestCase {
    let app = XCUIApplication()

    func launch(_ options: String, _ extra: [String: String] = [:], large: Bool = false) {
        continueAfterFailure = false
        app.launchEnvironment = extra.merging(["HEYMAC_DEMO": "brain,quiet," + options]) { a, _ in a }
        app.launchArguments = large ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"] : []
        app.launch()
    }

    /// Leaves a picture and the element tree of what went wrong.
    override func record(_ issue: XCTIssue) {
        shot("FAILED " + name)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "FAILED tree " + name
        tree.lifetime = .keepAlways
        add(tree)
        super.record(issue)
    }

    func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    func text(_ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    func see(_ element: XCUIElement, _ seconds: TimeInterval = 8, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: seconds), "\(element)", line: line)
    }
    func tap(_ element: XCUIElement, line: UInt = #line) { see(element, line: line); element.tap() }
    /// Buttons by visible name.
    @nonobjc func tap(_ name: String, line: UInt = #line) { tap(button(name), line: line) }

    /// Scrolls down, then back up, until the element can be tapped.
    func find(_ element: XCUIElement, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 2)
        // Short drags. A swipe can jump past a row in the small desk window.
        for step in 0..<24 where !(element.exists && element.isHittable) {
            let list = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app
            let low = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let high = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            let (from, to) = step < 12 ? (low, high) : (high, low)
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(element.isHittable, "\(element)", line: line)
    }

    func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// Everything that can be tapped is big enough and on screen.
    func checkTargets(line: UInt = #line) {
        for button in app.buttons.allElementsBoundByIndex where button.exists && button.isHittable {
            XCTAssertGreaterThanOrEqual(button.frame.height.rounded(), 20, button.label, line: line)
            XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(button.frame), button.label, line: line)
        }
    }
}
