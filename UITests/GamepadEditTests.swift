import XCTest

/// Walks through the gamepad editor in landscape and saves screenshots to $SHOTS.
/// If the Mac asks for a code, waits for it in $SHOTS/code.txt (see PairingTests).
final class GamepadEditTests: XCTestCase {
    private var app: XCUIApplication!

    /// XCUITest screenshots come out cropped in landscape: ask the Mac to take them
    /// (a script that watches $SHOTS/*.req and runs `simctl io screenshot`).
    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        FileManager.default.createFile(atPath: "\(dir)/\(name).req", contents: nil)
        sleep(3)
    }

    private func tap(_ x: Double, _ y: Double) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    func testEditor() throws {
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["SHOTS"])
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments += ["-hasSeenTour", "YES"]
        app.launch()
        let notNow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) { notNow.tap() }

        let tabs = app.tabBars
        let field = app.textFields["Pairing code"]
        if !tabs.buttons["Control"].waitForExistence(timeout: 8) {
            if !field.exists {  // on launch it already tries the remembered Mac on its own
                let mac = app.buttons.containing(.staticText, identifier: "On this network").firstMatch
                XCTAssertTrue(mac.waitForExistence(timeout: 15))
                mac.tap()
            }
            if field.waitForExistence(timeout: 10) {
                let file = URL(fileURLWithPath: "\(dir)/code.txt")
                var code = ""
                for _ in 0..<120 where code.count != 6 {
                    code = (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if code.count != 6 { sleep(1) }
                }
                field.typeText(code)
            }
            XCTAssertTrue(tabs.buttons["Control"].waitForExistence(timeout: 15), "didn't connect")
        }

        tabs.buttons["Gamepad"].tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2); shot("g1-play")
        app.buttons["Edit Gamepad"].tap(); sleep(1)
        // Always start from the default layout (the previous run's one was saved).
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Layout'")).firstMatch.tap(); sleep(1)
        app.buttons["Reset to Default…"].firstMatch.tap(); sleep(1)
        app.buttons["Reset Layout"].firstMatch.tap(); sleep(1); shot("g2-edit")
        app.buttons["Space"].firstMatch.tap(); sleep(1); shot("g3-button")
        app.staticTexts["Key"].firstMatch.tap(); sleep(1); shot("g4-keys")
        app.buttons["Return"].firstMatch.tap(); sleep(1); shot("g5-key-picked")
        app.buttons["Done"].firstMatch.tap(); sleep(1)
        app.buttons["Joystick"].firstMatch.tap(); sleep(1); shot("g6-joystick")
        app.buttons["Done"].firstMatch.tap(); sleep(2)  // the top bar animates back in
        app.buttons["Add Control"].firstMatch.tap(); sleep(1); shot("g7-add")
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Button'")).firstMatch.tap(); sleep(1); shot("g7b-new")  // adds it and opens its inspector
        app.buttons["Delete Control"].firstMatch.tap(); sleep(1)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Layout'")).firstMatch.tap(); sleep(1); shot("g8-layouts")
        app.buttons["Duplicate"].firstMatch.tap(); sleep(1); shot("g9-copy")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Layout'")).firstMatch.tap(); sleep(1)
        app.buttons["Delete Layout…"].firstMatch.tap(); sleep(1)
        app.buttons["Delete Layout"].firstMatch.tap(); sleep(1)
        app.buttons["Done"].firstMatch.tap(); sleep(1)
        app.buttons["Exit Gamepad"].firstMatch.tap(); sleep(1)
        XCUIDevice.shared.orientation = .portrait
    }
}
