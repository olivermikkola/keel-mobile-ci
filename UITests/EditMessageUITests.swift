import XCTest

final class EditMessageUITests: XCTestCase {
    func testASentMessageCanBeEditedAndCancelled() {
        let app = XCUIApplication()
        app.launch()
        app.navigationBars.buttons["New chat"].tap()
        let example = app.buttons["tryCalculation"]
        XCTAssertTrue(example.waitForExistence(timeout: 10))
        example.tap()
        app.buttons["sendMessageButton"].tap()
        XCTAssertTrue(app.staticTexts["391"].waitForExistence(timeout: 5))
        let edit = app.buttons["editMessageButton"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        let field = app.descendants(matching: .any)["localChatInput"].firstMatch
        XCTAssertEqual(field.value as? String, "What is 17 × 23?")
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Editing a sent message"; image.lifetime = .keepAlways; add(image)
        app.buttons["cancelEditButton"].tap()
        XCTAssertNotEqual(field.value as? String, "What is 17 × 23?")
        XCTAssertTrue(app.staticTexts["391"].exists, "Cancelling changes nothing")
        edit.tap()
        field.typeText("0")
        app.buttons["sendMessageButton"].tap()
        XCTAssertTrue(app.staticTexts["391"].waitForNonExistence(timeout: 5))
    }
}
