import XCTest

/// Decisions must be reachable without scrolling the transcript. Driven by a
/// recorded session (one approval, one staged edit); no network, no host.
final class ComputerDecisionsUITests: XCTestCase {
    private func capture(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name; screenshot.lifetime = .keepAlways; add(screenshot)
    }

    func testDecisionsArePinnedAboveTheComposer() {
        let app = XCUIApplication()
        app.launchArguments += ["--computer-decisions-fixture"]
        app.launch()

        XCTAssertTrue(app.buttons["Menu"].waitForExistence(timeout: 10))
        app.buttons["Menu"].tap()
        app.buttons["sidebarComputerHost"].tap()

        let bar = app.otherElements["computerDecisionBar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(bar.staticTexts["2 waiting"].exists, "The bar states how many decisions are queued")
        XCTAssertTrue(bar.buttons["Allow once"].exists, "The approval is inside the bar")
        XCTAssertFalse(app.scrollViews.buttons["Allow once"].exists, "The approval is no longer in the transcript")
        // The model's own checklist, when it wrote one.
        let plan = app.otherElements["computerPlanBand"]
        XCTAssertTrue(plan.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(plan.staticTexts["1 of 3"].exists, "The strip states progress")
        XCTAssertTrue(plan.staticTexts["Thread the key through retries"].exists, "The current step is shown")
        capture(app, "Plan spine")

        // The activity strip shows what ran, with the host's timings.
        let band = app.otherElements["computerActivityBand"]
        XCTAssertTrue(band.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(band.staticTexts["read_file src/charge.rs"].exists, "Activity rows name the tool and its argument")
        XCTAssertTrue(band.staticTexts["84ms"].exists, "The row carries the host's duration")
        capture(app, "Activity strip and pinned decisions")

        // The second decision is one tap away, not a scroll away.
        let toggle = app.buttons["computerDecisionsToggle"]
        XCTAssertTrue(toggle.exists)
        toggle.tap()
        XCTAssertTrue(app.buttons["Apply"].waitForExistence(timeout: 5), "Expanding reveals the staged edit")
        capture(app, "All decisions")
    }
}
