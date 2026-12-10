import XCTest

/// First run end to end: tour, pairing with a wrong code and then the right one.
/// The Mac shows the code, so the test waits for someone to write it to $SHOTS/code.txt.
/// Needs a freshly installed app (a new token the Mac doesn't know).
final class PairingTests: XCTestCase {
    private var app: XCUIApplication!

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    func testFirstPairing() throws {
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["SHOTS"])
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launch()
        let notNow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) { notNow.tap() }

        XCTAssertTrue(app.buttons["Next"].waitForExistence(timeout: 10), "no tour")
        for page in 0..<3 {
            sleep(2); shot("p\(page)-tour")
            app.buttons["Next"].tap()
        }
        sleep(2); shot("p3-tour")
        app.buttons["Get Started"].tap()

        let mac = app.buttons.containing(.staticText, identifier: "On this network").firstMatch
        XCTAssertTrue(mac.waitForExistence(timeout: 15), "didn't find the Mac")
        mac.tap()
        let field = app.textFields["Pairing code"]
        XCTAssertTrue(field.waitForExistence(timeout: 15), "didn't ask for a code")
        sleep(1); shot("p4-code")

        field.typeText("000000")
        XCTAssertTrue(app.staticTexts["That code didn't match. Try again."].waitForExistence(timeout: 5))
        sleep(1); shot("p5-wrong-code")

        let file = URL(fileURLWithPath: "\(dir)/code.txt")
        var code = ""
        for _ in 0..<120 where code.count != 6 {
            code = (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if code.count != 6 { sleep(1) }
        }
        field.typeText(code)
        XCTAssertTrue(app.tabBars.buttons["Control"].waitForExistence(timeout: 15), "didn't connect with the code")
        sleep(1); shot("p6-connected")
    }
}
