import XCTest

/// Walks through the app against a real Mac on the same machine (Bonjour). Saves one screenshot per screen to $SHOTS.
final class FlowTests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    func testConnectAndTabs() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-hasSeenTour", "YES"]  // skip the first-run tour
        app.launch()
        let control = app.tabBars.buttons["Control"]
        if !control.waitForExistence(timeout: 12) {
            shot(app, "1-list")
            let mac = app.buttons.containing(.staticText, identifier: "On this network").firstMatch
            XCTAssertTrue(mac.waitForExistence(timeout: 15), "the Mac doesn't show up")
            mac.tap()  // the first time the Mac asks to accept; an external script accepts it
        }
        XCTAssertTrue(control.waitForExistence(timeout: 40), "didn't connect")
        shot(app, "2-control")
        for (tab, file, wait) in [("Terminal", "3-terminal", 3), ("Screen", "4-screen", 6), ("Gamepad", "5-gamepad", 2)] {
            if !app.tabBars.buttons[tab].exists { app.buttons["Back"].firstMatch.tap() }
            app.tabBars.buttons[tab].tap(); sleep(UInt32(wait)); shot(app, file)
        }
    }
}
