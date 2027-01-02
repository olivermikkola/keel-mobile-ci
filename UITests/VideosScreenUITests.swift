import XCTest

/// The Videos screen opens from the menu. This fixture has no chat model or
/// narration voice, so it shows what to download and keeps Make video off.
/// The pipeline itself is covered by VideosScreenTests.
final class VideosScreenUITests: XCTestCase {
    func testVideosOpensFromTheMenuAndSaysWhatItNeeds() {
        let app = XCUIApplication()
        app.launchArguments = ["--saved-task-fixture", "--reset-saved-task-fixture", "--appearance-dark"]
        app.launch()
        app.openFromMenu("videos")
        let make = app.buttons["makeVideo"]
        XCTAssertTrue(make.waitForExistence(timeout: 5))
        XCTAssertFalse(make.isEnabled, "No photos, voice or model yet")
        XCTAssertTrue(app.buttons["videoAddPhotos"].exists)
        XCTAssertTrue(app.textFields["videoAbout"].exists || app.textViews["videoAbout"].exists)
        XCTAssertTrue(app.buttons["videoDownloadVoice"].exists)
        XCTAssertTrue(app.buttons["studioDownloadModel"].exists || app.buttons["studioUseModel"].exists,
                      "The chat model can be set up from Videos, without a trip to Models")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Videos screen before setup"; shot.lifetime = .keepAlways; add(shot)
    }

    func testMusicMadeByKeelCanBeHeardAndRemoved() {
        let app = XCUIApplication()
        app.launchArguments = ["--saved-task-fixture", "--reset-saved-task-fixture", "--appearance-dark"]
        app.launch()
        app.openFromMenu("videos")
        let add = app.buttons["videoAddMusic"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        for _ in 0..<4 where !add.isHittable { app.swipeUp() }
        add.tap()
        let calm = app.buttons["Calm"]
        XCTAssertTrue(calm.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Choose a file…"].exists)
        calm.tap()
        // An unoptimised build composes slower than the app people get.
        XCTAssertTrue(app.staticTexts["Calm music"].waitForExistence(timeout: 60))
        XCTAssertTrue(app.buttons["videoPlayMusic"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Video with composed music"; shot.lifetime = .keepAlways; self.add(shot)
        app.buttons["Remove music"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
    }

    func testSuppliedScriptExplainsTimingAndNeedsNoWriter() {
        let app = XCUIApplication()
        app.launchArguments = ["--saved-task-fixture", "--reset-saved-task-fixture", "--appearance-dark"]
        app.launch()
        app.openFromMenu("videos")
        let mode = app.segmentedControls["videoScriptMode"].buttons["My script"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Camera notes")).firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["studioDownloadModel"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Video with supplied script"; shot.lifetime = .keepAlways; add(shot)
    }

    func testModelsRejectsUnsupportedCustomKokoroVoiceLinkWithoutDownloading() {
        let app = XCUIApplication()
        app.launchArguments = ["--chat-appearance-fixture", "--appearance-dark"]
        app.launch()
        app.openFromMenu("models")
        let field = app.textFields["kokoroVoiceLink"]
        for _ in 0..<12 where !field.exists { app.swipeUp() }
        // A swipe can stop with the field under the navigation bar, where a tap
        // reaches the bar and typing has no focus, or fling past it. From here
        // move by a fixed distance, without a fling, in whichever direction is needed.
        let top = max(app.navigationBars.firstMatch.frame.maxY, 120) + 20
        for _ in 0..<12 where field.exists {
            let tooHigh = field.frame.minY < top
            if !tooHigh, field.isHittable, field.frame.maxY < app.frame.maxY - 80 { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: tooHigh ? 150 : -150)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(field.isHittable)
        XCTAssertTrue(app.buttons["importKokoroVoiceFile"].exists)
        let submit = app.buttons["addKokoroVoiceLink"]
        XCTAssertFalse(submit.isEnabled)
        field.tap()
        field.typeText("https://example.test/bf_emma.json")
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        let error = app.staticTexts["narrationVoiceError"]
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(error.label.contains("huggingface.co"), error.label)
        XCTAssertEqual(field.value as? String, "https://example.test/bf_emma.json")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Custom Kokoro voice rejects non-Hugging-Face link"; shot.lifetime = .keepAlways; add(shot)
    }
}
