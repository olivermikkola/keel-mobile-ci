import XCTest

final class FinnishUITests: XCTestCase {
    func testTheMainScreensAreInFinnish() {
        let app = XCUIApplication()
        app.launchArguments = ["--first-run-without-system-model", "-AppleLanguages", "(fi)", "-AppleLocale", "fi_FI"]
        app.launch()
        app.navigationBars.buttons["Uusi keskustelu"].tap()
        XCTAssertTrue(app.staticTexts["Miten voin auttaa?"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["downloadRecommendedModel"].exists)
        capture(app, "Finnish: new chat")
        app.buttons["tryCalculation"].tap()
        app.buttons["sendMessageButton"].tap()
        XCTAssertTrue(app.staticTexts["391"].waitForExistence(timeout: 5), "The Finnish question is worked out without a model")
        XCTAssertTrue(app.staticTexts["Laskettu tällä laitteella"].exists)
        capture(app, "Finnish: an answer")
        app.navigationBars.buttons["Valikko"].tap()
        let customize = app.buttons["menu-customize"]
        XCTAssertTrue(customize.waitForExistence(timeout: 5))
        capture(app, "Finnish: menu")
        customize.tap()
        XCTAssertTrue(app.navigationBars["Mukauta"].waitForExistence(timeout: 5))
        capture(app, "Finnish: Customize")
    }

    /// German has the longest words of the languages Keel ships.
    func testTheMainScreensAreInGerman() {
        let app = XCUIApplication()
        app.launchArguments = ["--first-run-without-system-model", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
        app.navigationBars.buttons["Neuer Chat"].tap()
        XCTAssertTrue(app.staticTexts["Wie kann ich helfen?"].waitForExistence(timeout: 10))
        capture(app, "German: new chat")
        app.buttons["tryCalculation"].tap()
        app.buttons["sendMessageButton"].tap()
        XCTAssertTrue(app.staticTexts["391"].waitForExistence(timeout: 5), "The German question is worked out without a model")
        app.navigationBars.buttons["Menü"].tap()
        let customize = app.buttons["menu-customize"]
        XCTAssertTrue(customize.waitForExistence(timeout: 5))
        customize.tap()
        XCTAssertTrue(app.navigationBars["Anpassen"].waitForExistence(timeout: 5))
        capture(app, "German: Customize")
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name; image.lifetime = .keepAlways; add(image)
    }
}
