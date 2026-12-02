import XCTest

final class ShareSmokeTests: XCTestCase {
    @MainActor
    func testNativeShareExtensionSavesCSV() throws {
        let app = XCUIApplication()
        let keel = XCUIApplication(bundleIdentifier: "com.olivermikkola.keelmobile")
        keel.launch()
        app.launch()
        app.buttons["Share test CSV"].tap()
        let keelActivity = app.buttons.matching(NSPredicate(format: "label ==[c] %@ OR identifier CONTAINS[c] %@", "Keel", "com.olivermikkola.keelmobile.share")).firstMatch
        if !keelActivity.waitForExistence(timeout: 8) || !keelActivity.isHittable {
            let more = app.buttons["More"].firstMatch
            if more.exists && !more.isHittable { more.swipeLeft() }
            XCTAssertTrue(more.waitForExistence(timeout: 10), app.debugDescription)
            more.tap()
        }
        XCTAssertTrue(keelActivity.waitForExistence(timeout: 10), app.debugDescription)
        keelActivity.tap()
        let action = app.buttons["shareNewChat"]
        XCTAssertTrue(action.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["sales.csv"].exists, app.debugDescription)
        action.tap()
        XCTAssertTrue(app.staticTexts["Saved to Keel"].waitForExistence(timeout: 10), app.debugDescription)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Native Send to Keel saved CSV"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Done"].firstMatch.tap()
        keel.activate()
        let filename = keel.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "sales.csv")).firstMatch
        XCTAssertTrue(filename.waitForExistence(timeout: 15), keel.debugDescription)
    }
}
