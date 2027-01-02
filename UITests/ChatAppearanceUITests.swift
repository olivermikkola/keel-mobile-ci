import UIKit
import XCTest

final class ChatAppearanceUITests: XCTestCase {
    func testDarkConversationAndCopyCode() {
        let app = XCUIApplication()
        app.launchArguments = ["--chat-appearance-fixture", "--appearance-dark"]
        app.launch()
        let copy = app.buttons["Copy code"]
        XCTAssertTrue(copy.waitForExistence(timeout: 10))
        copy.tap()
        XCTAssertTrue(app.buttons["Code copied"].waitForExistence(timeout: 10))
        capture(app, "Keel dark conversation and code copy - recorded UI content")
        XCTAssertFalse(app.buttons["Send message"].isEnabled, "Appearance fixtures must not install or simulate a model.")
    }

    func testLightConversation() {
        let app = XCUIApplication()
        app.launchArguments = ["--chat-appearance-fixture", "--appearance-light"]
        app.launch()
        XCTAssertTrue(app.buttons["Copy code"].waitForExistence(timeout: 10))
        capture(app, "Keel paper conversation - recorded UI content")
    }

    func testLatestButtonFloatsOverTheConversation() {
        let app = XCUIApplication()
        app.launchArguments = ["--chat-appearance-fixture", "--appearance-dark",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        app.launch()
        XCTAssertTrue(app.buttons["Copy code"].waitForExistence(timeout: 10))
        let tag = app.staticTexts["onThisiPhone"]
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        XCTAssertLessThan(tag.frame.midY, app.buttons["composerAddMenu"].frame.minY - 7,
                          "The tag sits on the message box's top edge, not inside the box.")
        let latest = app.buttons["jumpToLatest"]
        for _ in 0..<3 { app.swipeUp() }
        XCTAssertFalse(latest.exists, "Nothing to jump to at the end of the chat.")
        app.swipeDown()
        XCTAssertTrue(latest.waitForExistence(timeout: 5))
        capture(app, "Latest button floating over the conversation")
        // The empty left margin looks the same beside the button as above it: no bar.
        let screen = app.screenshot().image
        let beside = brightness(of: screen, at: CGPoint(x: 6, y: latest.frame.midY))
        let above = brightness(of: screen, at: CGPoint(x: 6, y: latest.frame.minY - 60))
        XCTAssertEqual(beside, above, accuracy: 4)
        latest.tap()
        XCTAssertTrue(latest.waitForNonExistence(timeout: 5))
        capture(app, "End of the conversation after Latest")
    }

    func testReopenedModelRefusalHasNoRetryAction() {
        let app = XCUIApplication()
        app.launchArguments = ["--model-refusal-fixture", "--appearance-light"]
        app.launch()
        let refusal = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "declined this request")).firstMatch
        XCTAssertTrue(refusal.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["continueReplyButton"].exists)
        XCTAssertFalse(app.buttons["guardrailRetryLocalButton"].exists)
        capture(app, "Keel reopened chat after a model refusal")
    }

    func testLargeTextKeepsCodeCopyAndModelNavigationReachable() {
        let app = XCUIApplication()
        app.launchArguments = ["--chat-appearance-fixture", "--appearance-dark",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let copy = app.buttons["Copy code"]
        XCTAssertTrue(copy.waitForExistence(timeout: 10))
        for _ in 0..<6 where !copy.isHittable { app.swipeUp() }
        XCTAssertTrue(copy.isHittable)
        copy.tap()
        XCTAssertTrue(app.buttons["Code copied"].waitForExistence(timeout: 10))
        capture(app, "Keel largest text code controls - recorded UI content")
        app.openFromMenu("models")
        XCTAssertTrue(app.navigationBars["Models"].waitForExistence(timeout: 5))
        capture(app, "Keel largest text model library")
    }

    func testQuickRepliesCanEnableCreationWithoutLosingDraft() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["New chat"].waitForExistence(timeout: 10))
        app.buttons["New chat"].tap()
        let add = app.buttons["composerAddMenu"]
        add.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let picker = app.buttons["modePicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.tap()
        let quick = app.buttons["mode-chat"]
        XCTAssertTrue(quick.waitForExistence(timeout: 5))
        quick.tap()
        let field = app.descendants(matching: .any)["localChatInput"].firstMatch
        field.tap()
        field.typeText("Make a chart")
        let enable = app.buttons["enableCreation"]
        XCTAssertTrue(enable.waitForExistence(timeout: 5))
        XCTAssertTrue(enable.label.contains("Enable file creation"))
        capture(app, "Creation offered in a quick chat")
        enable.tap()
        XCTAssertTrue(enable.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Make a chart")
    }

    func testBrandedFirstLaunchInDarkAppearance() {
        let app = XCUIApplication()
        app.launchArguments = ["--appearance-dark", "--first-run-without-system-model"]
        app.launch()
        app.navigationBars.buttons["New chat"].tap()
        XCTAssertTrue(app.buttons["setupLocalModel"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["downloadRecommendedModel"].isHittable)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Qwen3 · 0.6B")).firstMatch.exists)
        capture(app, "Keel dark first launch")
        app.buttons["setupLocalModel"].tap()
        XCTAssertTrue(app.navigationBars["Models"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["recommended-qwen3-06b"].exists)
        capture(app, "Keel dark model library")
    }

    func testAModelCanBeSetUpFromAnExistingChat() {
        let app = XCUIApplication()
        app.launchArguments = ["--first-run-without-system-model", "--chat-appearance-fixture"]
        app.launch()
        XCTAssertTrue(app.buttons["Copy code"].waitForExistence(timeout: 10))
        let download = app.buttons["downloadRecommendedModel"]
        for _ in 0..<6 where !(download.exists && download.isHittable) { app.swipeUp() }
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        XCTAssertTrue(download.isHittable)
        capture(app, "Choose a starter model from an existing conversation")
    }

    func testLandscapeFirstLaunchShowsSetupAndCalculationWithoutScrolling() {
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["--first-run-without-system-model"]
        app.launch()
        app.navigationBars.buttons["New chat"].tap()
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.frame.width > app.frame.height
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 5), .completed)
        let download = app.buttons["downloadRecommendedModel"]
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        XCTAssertTrue(download.isHittable)
        XCTAssertTrue(app.buttons["tryCalculation"].isHittable)
        capture(app, "Keel landscape welcome with model download and sample calculation")
    }

    /// The red, green and blue average (0–255) of one point on a full-screen screenshot.
    private func brightness(of image: UIImage, at point: CGPoint) -> Double {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let dot = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in
            image.draw(at: CGPoint(x: -point.x, y: -point.y))
        }
        guard let pixel = dot.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return -1 }
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Double(bytes[0]) + Double(bytes[1]) + Double(bytes[2])) / 3
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name; image.lifetime = .keepAlways; add(image)
    }
}
