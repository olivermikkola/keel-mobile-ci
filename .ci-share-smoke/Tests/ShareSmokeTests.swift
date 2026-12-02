import XCTest

final class ShareSmokeTests: XCTestCase {
    @MainActor
    func testNativeShareExtensionSavesCSV() throws {
        let app = XCUIApplication()
        let keel = XCUIApplication(bundleIdentifier: "com.olivermikkola.keelmobile")
        let filename = "sales-\(UUID().uuidString.prefix(8)).csv"
        keel.launch()
        app.launchEnvironment["SHARE_SMOKE_FILENAME"] = filename
        app.launch()
        app.buttons["Share test CSV"].tap()
        let keelActivity = app.cells.matching(
            NSPredicate(format: "identifier == %@ AND label IN %@", "shareCell", ["Keel Mobile", "Keel"])
        ).firstMatch
        guard keelActivity.waitForExistence(timeout: 15) else {
            XCTFail(app.debugDescription)
            return
        }
        keelActivity.tap()
        let action = app.buttons["shareNewChat"]
        XCTAssertTrue(action.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts[filename].exists, app.debugDescription)
        action.tap()
        XCTAssertTrue(app.staticTexts["Saved to Keel"].waitForExistence(timeout: 10), app.debugDescription)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Native Send to Keel saved CSV"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Done"].firstMatch.tap()
        keel.activate()
        let attachment = keel.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", filename)).firstMatch
        XCTAssertTrue(attachment.waitForExistence(timeout: 15), keel.debugDescription)
    }
}
