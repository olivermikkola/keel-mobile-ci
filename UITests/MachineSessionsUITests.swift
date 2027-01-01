import XCTest

/// The menu's machine section, driven by a recorded session list (no network,
/// no Keychain). Proves ordering and labels; it says nothing about a real
/// computer's behaviour.
final class MachineSessionsUITests: XCTestCase {
    private func capture(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name; screenshot.lifetime = .keepAlways; add(screenshot)
    }

    func testMenuOrdersSessionsByWhatNeedsAHuman() {
        let app = XCUIApplication()
        app.launchArguments += ["--computer-sessions-fixture"]
        app.launch()

        XCTAssertTrue(app.buttons["Menu"].waitForExistence(timeout: 10))
        app.buttons["Menu"].tap()

        let host = app.buttons["sidebarComputerHost"]
        XCTAssertTrue(host.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(host.value as? String, "Online · 1 waiting",
                       "The section header states the machine's condition before any row")

        // Needs-you first, then running, then the newest idle one. Four threads
        // exist, so only the first three are listed.
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "sidebarSession-"))
        XCTAssertEqual(rows.count, 3, "The menu lists three sessions and offers the rest behind See all")
        XCTAssertEqual(rows.element(boundBy: 0).identifier, "sidebarSession-fx-needs")
        XCTAssertEqual(rows.element(boundBy: 1).identifier, "sidebarSession-fx-running")
        XCTAssertEqual(rows.element(boundBy: 2).identifier, "sidebarSession-fx-idle-recent")
        XCTAssertEqual(rows.element(boundBy: 0).value as? String, "Needs you")
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("feat/retry"),
                      "The row names the branch, not just the folder: \(rows.element(boundBy: 0).label)")
        XCTAssertEqual(rows.element(boundBy: 1).value as? String, "Running")

        XCTAssertTrue(app.buttons["sidebarSessionsSeeAll"].exists)
        capture(app, "Menu with paired sessions")

        // Tapping a row opens that session's chat, not a blank composer.
        rows.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["api-migration"].waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "Opened session")
    }
}
