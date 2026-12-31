import XCTest

/// "Send to Keel": what the share extension saves in the App Group is picked
/// up when Keel opens. Photos sent with "Make a video" open Videos with them
/// picked and the sentence filled in. (The share sheet itself belongs to
/// another app and is not driven here.)
final class ShareToKeelUITests: XCTestCase {
    func testTikTokLinkOffersToAddTheActualClip() {
        let app = XCUIApplication()
        app.launchArguments = ["--shared-social-link-fixture"]
        app.launch()
        let addClip = app.buttons["addSharedClip"]
        guard addClip.waitForExistence(timeout: 15) else {
            XCTFail("The shared link should show a reachable Add clip button")
            return
        }
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Only the link came through.")).firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "TikTok link with Add clip action"; shot.lifetime = .keepAlways; add(shot)

        addClip.tap()
        let pickerDismiss = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "Close"])).firstMatch
        XCTAssertTrue(pickerDismiss.waitForExistence(timeout: 10), "the system Photos picker opens")
        let picker = XCTAttachment(screenshot: app.screenshot())
        picker.name = "Photos picker opened from the shared TikTok link"
        picker.lifetime = .keepAlways
        add(picker)
    }

    func testSharedPhotosOpenVideosWithThemPicked() {
        let app = XCUIApplication()
        app.launchArguments = ["--shared-photos-fixture"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Studio"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Remove photo 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["studioMode-video"].isSelected)
        XCTAssertTrue(app.buttons["Remove photo 2"].exists)
        XCTAssertFalse(app.buttons["Remove photo 3"].exists)
        let about = app.descendants(matching: .any).matching(identifier: "videoAbout").firstMatch
        XCTAssertEqual(about.value as? String, "Ruben at the beach")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Shared photos opened in Videos"; shot.lifetime = .keepAlways; add(shot)

        // Opened once: a relaunch does not open it again.
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.buttons["Menu"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars["Studio"].waitForExistence(timeout: 3))
    }

    func testSharedPhotosOpenCarouselsOnceAndDoNotStickOnReopen() {
        let app = XCUIApplication()
        app.launchArguments = ["--shared-carousel-fixture"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Studio"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Remove photo 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["studioMode-carousel"].isSelected)
        XCTAssertTrue(app.buttons["Remove photo 2"].exists)
        XCTAssertFalse(app.buttons["Remove photo 3"].exists)
        let about = app.descendants(matching: .any).matching(identifier: "carouselAbout").firstMatch
        XCTAssertEqual(about.value as? String, "Keel on my phone")

        // Closing Carousels and reopening it from Apps starts clean (no stale shared photos).
        app.navigationBars["Studio"].buttons["Done"].tap()
        app.openFromMenu("carousels")
        XCTAssertTrue(app.navigationBars["Studio"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Remove photo 1"].waitForExistence(timeout: 2))
    }
}
