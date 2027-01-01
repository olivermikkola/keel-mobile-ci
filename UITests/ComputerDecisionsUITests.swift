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
        let row = band.buttons["computerActivityRow-a1"]
        XCTAssertTrue(row.exists, app.debugDescription)
        XCTAssertTrue(row.label.contains("read_file src/charge.rs"), "Activity rows name the tool and its argument: \(row.label)")
        XCTAssertTrue(row.label.contains("84ms"), "The row carries the host's duration: \(row.label)")
        capture(app, "Activity strip and pinned decisions")

        // A finished step opens to what the tool returned.
        row.tap()
        let result = app.staticTexts["computerToolResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(result.label, "pub fn charge(order: &Order) -> Receipt {")
        capture(app, "Tool result")
        app.buttons["computerToolResultClose"].tap()
        XCTAssertTrue(result.waitForNonExistence(timeout: 5))

        // The second decision is one tap away, not a scroll away.
        let toggle = app.buttons["computerDecisionsToggle"]
        XCTAssertTrue(toggle.exists)
        toggle.tap()
        let review = app.buttons["computerReviewEdit-ed1"]
        XCTAssertTrue(review.waitForExistence(timeout: 5), "Expanding reveals the staged edit")
        XCTAssertFalse(app.buttons["Always"].exists, "The computer never honours Always for a command")
        capture(app, "All decisions")

        // The reply has not finished, so the computer would refuse a decision.
        review.tap()
        let apply = app.buttons["computerReviewApply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(apply.isEnabled)
        XCTAssertFalse(app.buttons["computerReviewDiscard"].isEnabled)
        XCTAssertTrue(app.staticTexts["computerReviewBlocked"].exists, "The screen says why")
        capture(app, "Review while the computer works")
    }

    func testReviewShowsEveryChangeAndMovesToTheNextFile() {
        let app = XCUIApplication()
        app.launchArguments += ["--computer-review-fixture"]
        app.launch()

        XCTAssertTrue(app.buttons["Menu"].waitForExistence(timeout: 10))
        app.buttons["Menu"].tap()
        app.buttons["sidebarComputerHost"].tap()
        let review = app.buttons["computerReviewEdit-ed1"]
        XCTAssertTrue(review.waitForExistence(timeout: 10), app.debugDescription)
        review.tap()

        func line(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        XCTAssertTrue(line("Added line 2: line 2, changed near the top").waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(line("Added line 190: line 190, changed near the end").exists
            || { app.swipeUp(); return line("Added line 190: line 190, changed near the end").waitForExistence(timeout: 5) }(),
            "A change far down the file is shown too")
        XCTAssertFalse(line("Unchanged line 100: line 100").exists, "Unchanged stretches are left out")
        capture(app, "Review a changed file")

        app.buttons["computerReviewApply"].tap()
        XCTAssertTrue(line("Added line 1: pub const RETRIES: u32 = 3;").waitForExistence(timeout: 5), "The next file opens")
        capture(app, "Review a new file")
        app.buttons["computerReviewDiscard"].tap()
        XCTAssertTrue(app.buttons["computerReviewDiscard"].waitForNonExistence(timeout: 5), "The review closes after the last file")
        XCTAssertFalse(app.otherElements["computerDecisionBar"].exists, "Nothing is waiting any more")
    }

    func testApplyAllAsksOnceAndAnAppliedFileCanBeUndone() {
        let app = XCUIApplication()
        app.launchArguments += ["--computer-review-fixture"]
        app.launch()

        XCTAssertTrue(app.buttons["Menu"].waitForExistence(timeout: 10))
        app.buttons["Menu"].tap()
        app.buttons["sidebarComputerHost"].tap()
        let changed = app.buttons["computerChangedFiles"]
        XCTAssertTrue(changed.waitForExistence(timeout: 10), app.debugDescription)
        changed.tap()

        let applyAll = app.buttons["computerApplyAll"]
        XCTAssertTrue(applyAll.waitForExistence(timeout: 5), app.debugDescription)
        capture(app, "Changed files")
        applyAll.tap()
        let question = app.alerts["Apply all 2?"]
        XCTAssertTrue(question.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(question.staticTexts["Changes 1 file, creates 1."].exists, "The question says what happens")
        capture(app, "Apply all question")
        question.buttons["Apply all"].tap()
        XCTAssertTrue(applyAll.waitForNonExistence(timeout: 5), "The review closes when nothing is waiting")
        XCTAssertFalse(app.otherElements["computerDecisionBar"].exists)

        XCTAssertTrue(changed.waitForExistence(timeout: 5), "Applied files can still be opened")
        changed.tap()
        let row = app.buttons["computerReviewRow-ed2"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        row.tap()
        let undo = app.buttons["computerReviewUndo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), app.debugDescription)
        undo.tap()
        XCTAssertTrue(app.staticTexts["Undone"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(undo.exists)
        capture(app, "Undone")
    }

    func testCopyButtonCopiesAssistantReply() {
        let app = XCUIApplication()
        app.launchArguments += ["--computer-review-fixture"]
        app.launch()

        XCTAssertTrue(app.buttons["Menu"].waitForExistence(timeout: 10))
        app.buttons["Menu"].tap()
        app.buttons["sidebarComputerHost"].tap()

        let copyButton = app.buttons["computerCopyReply-m2"]
        XCTAssertTrue(copyButton.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(copyButton.label, "Copy reply")
        XCTAssertFalse(app.buttons["computerCopyReply-m1"].exists, "User messages do not show the assistant Copy button")
        copyButton.tap()

        let copiedPredicate = NSPredicate(format: "label == %@", "Copied")
        let expectation = XCTNSPredicateExpectation(predicate: copiedPredicate, object: copyButton)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 3), .completed, "Copy button flips to Copied after tapping")
        capture(app, "Assistant reply copied")
    }

    func testAnApprovalOpensInFullAndTheAwayLineCanBeHidden() {
        let app = XCUIApplication()
        app.launchArguments += ["--computer-decisions-fixture"]
        app.launch()

        XCTAssertTrue(app.buttons["Menu"].waitForExistence(timeout: 10))
        app.buttons["Menu"].tap()
        app.buttons["sidebarComputerHost"].tap()

        let away = app.buttons["computerAwayDigest"]
        XCTAssertTrue(away.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(away.label.contains("api-migration needs you"), away.label)
        capture(app, "While you were away")
        app.buttons["computerAwayDismiss"].tap()
        XCTAssertTrue(away.waitForNonExistence(timeout: 5))

        app.buttons["computerApprovalDetails-ap1"].tap()
        let question = app.staticTexts["computerApprovalQuestion"]
        XCTAssertTrue(question.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(question.label, "Run this command on Studio?")
        XCTAssertTrue(app.staticTexts["cargo test charge::retry -- --nocapture"].exists, app.debugDescription)
        XCTAssertFalse(app.buttons["computerApprovalAlways"].exists, "The computer never honours Always for a command")
        capture(app, "Approval on the whole screen")
        app.buttons["computerApprovalAllow"].tap()

        XCTAssertTrue(question.waitForNonExistence(timeout: 5), "The screen closes after the last approval")
        XCTAssertTrue(app.buttons["computerReviewEdit-ed1"].waitForExistence(timeout: 5), "The staged edit is next")
    }
}
