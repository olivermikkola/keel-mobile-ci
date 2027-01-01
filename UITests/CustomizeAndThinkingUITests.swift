import XCTest

final class CustomizeAndThinkingUITests: XCTestCase {
    func testRoomReviewAttachesOnlyAfterConsent() throws {
        throw XCTSkip("RoomPlan and 3D CAD are held for 1.2 (Release12Features.roomPlanAnd3D)")
        let app = XCUIApplication()
        app.launchArguments = ["--room-review-fixture"]
        app.launch()
        XCTAssertTrue(app.buttons["New chat"].waitForExistence(timeout: 10))
        app.buttons["New chat"].tap()
        let add = app.buttons["composerAddMenu"]
        func openReview() {
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(app.buttons["scanRoom"].waitForExistence(timeout: 10))
            app.buttons["scanRoom"].tap()
            XCTAssertTrue(app.buttons["attachRoom"].waitForExistence(timeout: 10))
        }
        openReview()
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Review room measurements before attaching (fixture)"
        shot.lifetime = .keepAlways
        self.add(shot)
        let table = app.buttons["roomObject-2"]
        if !table.exists || !table.isHittable { app.swipeUp() }
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        table.tap()
        let dimensions = app.staticTexts["solidDimensions"]
        XCTAssertTrue(dimensions.waitForExistence(timeout: 15))
        XCTAssertTrue(dimensions.label.contains("1500"))
        XCTAssertTrue(dimensions.label.contains("800"))
        XCTAssertTrue(app.descendants(matching: .any)["solidRendered"].firstMatch.waitForExistence(timeout: 10))
        let box = XCTAttachment(screenshot: app.screenshot())
        box.name = "Scanned table dimensions in the 3D editor (fixture)"
        box.lifetime = .keepAlways
        self.add(box)
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Cancel"].tap()
        XCTAssertFalse(app.scrollViews["pendingAttachmentsTray"].exists)
        openReview()
        app.buttons["attachRoom"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["pendingAttachmentsTray"].waitForExistence(timeout: 10))
        let send = app.buttons["sendMessageButton"]
        XCTAssertTrue(send.isEnabled)
        send.tap()
        let open = app.buttons["openMeasuredPlan"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        let page = app.webViews.firstMatch
        let rotate = page.buttons["Rotate 90°"]
        XCTAssertTrue(rotate.waitForExistence(timeout: 30))
        if !rotate.isHittable { page.swipeUp() }
        rotate.tap()
        XCTAssertTrue(page.staticTexts["Trial layout"].waitForExistence(timeout: 10))
        let layout = XCTAttachment(screenshot: app.screenshot())
        layout.name = "Measured floor plan after rotating the table"
        layout.lifetime = .keepAlways
        self.add(layout)
        page.buttons["Reset"].tap()
        XCTAssertTrue(page.staticTexts["As scanned"].waitForExistence(timeout: 10))

    }

    func testCustomizeStandingInstructionsAndThinkingTogglePersist() {
        let app = XCUIApplication()
        app.launchArguments = ["--saved-task-fixture", "--reset-saved-task-fixture", "--appearance-dark"]
        app.launch()

        app.openFromMenu("customize")
        XCTAssertTrue(app.navigationBars["Customize"].waitForExistence(timeout: 5))
        let field = app.descendants(matching: .any).matching(identifier: "customInstructionsField").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Use metric units and concise bullet points.")
        let sheetShot = XCTAttachment(screenshot: app.screenshot())
        sheetShot.name = "Customize standing instructions sheet"
        sheetShot.lifetime = .keepAlways
        add(sheetShot)
        // While typing, the Save a person sees sits on the keyboard bar; the
        // one in the form is under the keyboard.
        let keyboardSave = app.buttons["keyboardSaveCustomInstructions"]
        XCTAssertTrue(keyboardSave.waitForExistence(timeout: 5))
        XCTAssertTrue(keyboardSave.isHittable)
        keyboardSave.tap()
        XCTAssertFalse(app.navigationBars["Customize"].waitForExistence(timeout: 2))

        let addMenu = app.buttons["composerAddMenu"]
        XCTAssertTrue(addMenu.waitForExistence(timeout: 5))
        addMenu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let toggle = app.buttons["thinkingToggleMenuOption"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "Thinking off")
        toggle.tap()

        addMenu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "Thinking on")
        let menuShot = XCTAttachment(screenshot: app.screenshot())
        menuShot.name = "Thinking toggle enabled in composer menu"
        menuShot.lifetime = .keepAlways
        add(menuShot)
    }

    func testBackupScreenOpensFromCustomize() {
        let app = XCUIApplication()
        app.launchArguments = ["--saved-task-fixture", "--reset-saved-task-fixture", "--appearance-dark"]
        app.launch()

        app.openFromMenu("customize")
        let appLanguage = app.buttons["appLanguageSettingsButton"]
        let replyLanguage = app.descendants(matching: .any).matching(identifier: "replyLanguagePicker").firstMatch
        let row = app.buttons["openBackup"]
        for _ in 0..<8 where !(row.exists && row.isHittable) { app.swipeUp() }
        XCTAssertTrue(appLanguage.waitForExistence(timeout: 5))
        XCTAssertTrue(replyLanguage.waitForExistence(timeout: 5))
        let langShot = XCTAttachment(screenshot: app.screenshot())
        langShot.name = "Customize language section"
        langShot.lifetime = .keepAlways
        add(langShot)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.navigationBars["Back up chats"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["saveBackup"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["restoreBackup"].isEnabled)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Back up chats"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
