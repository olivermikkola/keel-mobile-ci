import XCTest

/// The Studio: one screen for pictures, videos and carousels, each with
/// presets that turn a few short answers into the brief. The fixture has no
/// models, so these check the presets fill in and the brief is right; the
/// prompts the model reads are covered by StudioPresetTests.
final class StudioUITests: XCTestCase {
    func testPresetsFillTheBriefInEveryMode() {
        let app = XCUIApplication()
        app.launchArguments = ["--saved-task-fixture", "--reset-saved-task-fixture", "--appearance-dark"]
        app.launch()
        app.openFromMenu("images")
        XCTAssertTrue(app.navigationBars["Studio"].waitForExistence(timeout: 5))

        // Image: the preset wraps what is typed in its look.
        let product = app.buttons["preset-image.product"]
        XCTAssertTrue(product.waitForExistence(timeout: 5))
        product.tap()
        let prompt = app.descendants(matching: .any).matching(identifier: "imagePrompt").firstMatch
        prompt.tap(); prompt.typeText("a ceramic mug")
        let final = app.staticTexts["imageFinalPrompt"]
        XCTAssertTrue(final.waitForExistence(timeout: 3))
        XCTAssertEqual(final.label, "a ceramic mug, product photo on a clean white background, soft studio light, sharp focus")
        attach(app, "Studio image preset")

        // Video: fields in place of the free box; Edit as text shows the sentence they made.
        app.buttons["studioMode-video"].tap()
        let pet = app.buttons["preset-video.pet"]
        XCTAssertTrue(pet.waitForExistence(timeout: 5))
        pet.tap()
        let name = app.textFields["presetField-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "videoAbout").firstMatch.exists)
        name.tap(); name.typeText("Ruben\n")
        let animal = app.textFields["presetField-animal"]
        animal.tap(); animal.typeText("dog\n")
        attach(app, "Studio video preset")
        app.buttons["presetEditAsText"].tap()
        let about = app.descendants(matching: .any).matching(identifier: "videoAbout").firstMatch
        XCTAssertTrue(about.waitForExistence(timeout: 3))
        XCTAssertEqual(about.value as? String, "A funny video about Ruben, my dog.")

        // Carousel: its own presets.
        app.buttons["studioMode-carousel"].tap()
        let tips = app.buttons["preset-carousel.tips"]
        XCTAssertTrue(tips.waitForExistence(timeout: 5))
        tips.tap()
        XCTAssertTrue(app.textFields["presetField-topic"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["makeCarousel"].isEnabled)
        attach(app, "Studio carousel preset")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
}
