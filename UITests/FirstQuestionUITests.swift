import XCTest

final class FirstQuestionUITests: XCTestCase {
    func testAStarterAskedBeforeAnyModelWaitsInTheChatWithTheDownloadBesideIt() {
        let app = XCUIApplication()
        app.launchArguments = ["--first-run-without-system-model"]
        app.launch()
        app.navigationBars.buttons["New chat"].tap()
        let starter = app.buttons["Explain an idea"]
        XCTAssertTrue(starter.waitForExistence(timeout: 10))
        for _ in 0..<4 where !starter.isHittable { app.swipeUp() }
        capture(app, "First chat with suggestions before a model is downloaded")
        starter.tap()
        let waiting = app.descendants(matching: .any)["waitingForModel"].firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 5), "One tap sends the question")
        let download = app.buttons["downloadRecommendedModel"]
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        XCTAssertTrue(download.isHittable)
        capture(app, "First question waiting for the model download")
        app.terminate()
        app.launch()
        XCTAssertTrue(waiting.waitForExistence(timeout: 10), "The question is still there after a relaunch")
        app.navigationBars.buttons["New chat"].tap()
        XCTAssertTrue(app.buttons["setupLocalModel"].waitForExistence(timeout: 5))
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name; image.lifetime = .keepAlways; add(image)
    }
}
