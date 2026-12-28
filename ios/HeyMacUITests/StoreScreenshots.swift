import XCTest

/// Pictures for the App Store. Only `store-screenshots.sh` runs these.
final class StoreScreenshots: AppFlow {
    override func setUp() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["STORE"] == nil, "Only for the App Store")
        try await super.setUp()
    }

    private func settle(_ name: String) {
        Thread.sleep(forTimeInterval: 2)
        shot(name)
    }

    func testDesk() {
        launch("fresh,desk,stand,store", ["HEYMAC_SAY": "Hey Mac, what's the weather in Helsinki?"])
        tap(item("advance"))
        see(text("Helsinki: snow"))
        settle("1 desk weather")
        app.terminate()
        launch("fresh,desk,stand,store", ["HEYMAC_SAY": "Hey Mac, set a pasta timer for nine minutes"])
        tap(item("advance"))
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 8) { allow.tap() }
        see(text("Pasta has"))
        settle("2 desk timer")
    }

    func testCompanion() {
        launch("fresh,companion,memories,store")
        tap(app.tabBars.buttons["Lists"])
        see(button("rye bread"))
        tap("rye bread")
        settle("3 lists")
        app.terminate()
        launch("fresh,companion,store")
        for (question, answer) in [("Remember that I'm allergic to nuts", "allergic to nuts."), ("What's the weather in Helsinki?", "Helsinki: snow"), ("What can I cook with eggs and spinach?", "Shakshuka")] {
            tap(item("composer"))
            item("composer").typeText(question)
            tap(item("send"))
            see(text(answer))
        }
        settle("4 chat")
        app.terminate()
        launch("fresh,companion")
        tap(app.tabBars.buttons["Settings"])
        tap("Things to say")
        see(text("Wake me on weekdays"))
        settle("5 things to say")
    }
}
