import XCTest

/// Apple's own audit, for what VoiceOver needs: every element has a description and says what it is.
final class VoiceOverTests: AppFlow {
    private var isDesk: Bool { ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone11,2" }

    private func audit(_ screen: String) throws {
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait]) { issue in
            // The system keyboard isn't ours.
            if let element = issue.element, element.exists, self.app.keyboards.firstMatch.exists,
               self.app.keyboards.firstMatch.frame.intersects(element.frame) { return true }
            print("AUDIT \(screen): \(issue.compactDescription) \(issue.element?.debugDescription.prefix(300) ?? "")")
            return false
        }
        let order = app.descendants(matching: .any).allElementsBoundByIndex.filter { $0.isHittable && !$0.label.isEmpty }.map(\.label)
        XCTAssertFalse(order.contains("G4Background"), "The wallpaper is decoration")
        print("ORDER \(screen): \(order.joined(separator: " | "))")
    }

    func testDesk() throws {
        try XCTSkipUnless(isDesk, "Runs on the desk's iPhone")
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, set a pasta timer for nine minutes"])
        see(item("face"))
        try audit("desk")
        tap(item("advance"))
        see(item("countdown-pasta"))
        try audit("desk timer")
    }

    func testDeskSettings() throws {
        try XCTSkipUnless(isDesk, "Runs on the desk's iPhone")
        launch("fresh,desk", ["HEYMAC_SAY": "Hey Mac, open settings"])
        tap(item("advance"))
        see(text("Settings"))
        try audit("desk settings")
        for page in ["row-Alarms", "row-Night"] {
            find(item(page))
            item(page).tap()
            try audit(page)
            app.navigationBars.buttons["Settings"].tap()
        }
    }

    func testCompanion() throws {
        try XCTSkipIf(isDesk, "Runs on a current iPhone")
        launch("fresh")
        see(item("choose-companion"))
        try audit("role")
        launch("fresh,companion,memories,inbox")
        see(item("composer"))
        for tab in ["Chats", "From desk", "Lists", "Settings"] {
            tap(app.tabBars.buttons[tab])
            try audit(tab)
        }
    }
}
