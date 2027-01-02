import XCTest

final class LiveVisualCardUITests: XCTestCase {
    func testBillSplitAndDistanceCommitAndPersist() {
        let app = XCUIApplication()
        app.launch()
        app.navigationBars.buttons["New chat"].tap()

        let input = app.descendants(matching: .any)["localChatInput"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()

        // 1. Bill split incremental typing -> commit
        let preview = app.descendants(matching: .any)["liveVisualPreviewCard"].firstMatch
        input.typeText("$184")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        input.typeText(" dinner, 4 people")
        XCTAssertTrue(preview.exists)
        XCTAssertTrue(app.staticTexts["$46.00"].waitForExistence(timeout: 5))
        input.typeText(", 20% tip")
        XCTAssertTrue(preview.exists)
        XCTAssertTrue(app.staticTexts["$55.20"].waitForExistence(timeout: 5))
        capture(app, "Live preview - bill split")

        let send = app.buttons["sendMessageButton"]
        XCTAssertTrue(send.isEnabled)
        send.tap()

        let saved = app.descendants(matching: .any)["savedVisualCard"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["$55.20"].exists)

        // 2. Distance globe preview -> commit -> persists after relaunch
        input.tap()
        input.typeText("how far is tokyo from paris")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let kmLabel = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "km")).firstMatch
        XCTAssertTrue(kmLabel.waitForExistence(timeout: 5))
        capture(app, "Live preview - distance globe")
        send.tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))

        // Relaunch and confirm the latest saved card (distance globe) persisted.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["9,712 km"].waitForExistence(timeout: 10))
    }

    func testPlotAndColorPreviewsMorphAndClear() {
        let app = XCUIApplication()
        app.launch()
        app.navigationBars.buttons["New chat"].tap()

        let input = app.descendants(matching: .any)["localChatInput"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()

        // 1. 2D -> 3D plot incremental typing stays up after `-` and clears on unrelated prose
        // (Parenthesized expressions like sin(x) are covered in LiveVisualCardTests; iOS 26.4
        // simulator XCUITest typeText deadlocks TextInputUI on parentheses.)
        let preview = app.descendants(matching: .any)["liveVisualPreviewCard"].firstMatch
        input.typeText("plot x - 1")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        input.typeText(" - ")
        XCTAssertTrue(preview.exists)
        input.typeText("y")
        XCTAssertTrue(preview.exists)
        capture(app, "Live preview - 3D plot")
        input.typeText(" and explain")
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))

        // 2. Reset via New chat and verify color swatch live preview
        app.navigationBars.buttons["New chat"].tap()
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText("sunset orange, but darker")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        capture(app, "Live preview - sunset color swatch")
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
