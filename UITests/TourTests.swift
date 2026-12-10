import XCTest

/// Walks through every screen with the Mac already connected and saves a screenshot of each to $SHOTS
/// (TEST_RUNNER_SHOTS=<folder> xcodebuild test ... -only-testing:MacRemoteUITests/TourTests).
final class TourTests: XCTestCase {
    private var app: XCUIApplication!

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    func testTour() throws {
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments += ["-hasSeenTour", "YES"]  // skip the first-run tour
        app.launch()
        let tabs = app.tabBars
        XCTAssertTrue(tabs.buttons["Control"].waitForExistence(timeout: 20), "didn't connect")
        // Apple Account prompt specific to the simulator.
        let notNow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) { notNow.tap() }
        sleep(1)
        shot("01-control")
        for page in ["Arrows", "Shortcuts"] {
            app.buttons[page].tap(); sleep(1); shot("02-control-\(page)")
        }
        let title = app.navigationBars.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        title.tap(); sleep(1); shot("03-title-menu")
        app.buttons["All Macs…"].firstMatch.tap(); sleep(2); shot("04-macs")
        app.buttons["Done"].firstMatch.tap(); sleep(1)
        title.tap(); sleep(1)
        app.buttons["Disconnect"].firstMatch.tap(); sleep(2); shot("05-disconnected")
        app.buttons["Help"].firstMatch.tap(); sleep(1); shot("06-help")
        app.swipeUp(); sleep(1); shot("07-help-bottom")
        app.buttons["Done"].firstMatch.tap(); sleep(1)
        app.buttons.containing(.staticText, identifier: "On this network").firstMatch.tap()  // reconnect
        XCTAssertTrue(tabs.buttons["Control"].waitForExistence(timeout: 20), "didn't reconnect")
        sleep(1)

        tabs.buttons["Terminal"].tap(); sleep(2); shot("08-terminals")
        let cell = app.cells.firstMatch
        if cell.exists { cell.tap() } else { app.buttons["New Terminal"].firstMatch.tap() }
        sleep(2); shot("09-terminal")
        app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1)

        tabs.buttons["Screen"].tap(); sleep(3); shot("10-screen")
        app.buttons["Back"].firstMatch.tap(); sleep(1)
        tabs.buttons["Gamepad"].tap(); sleep(2); shot("11-gamepad")
        app.buttons["Exit Gamepad"].firstMatch.tap(); sleep(1)
    }
}
