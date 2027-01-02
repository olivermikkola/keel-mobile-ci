import XCTest

final class ScrollHangDiagUITests: XCTestCase {
    func testNormalText() { scroll([]) }
    func testLargeText() {
        scroll(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
    }

    private func scroll(_ extra: [String]) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--chat-appearance-fixture", "--appearance-dark"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["Copy code"].waitForExistence(timeout: 20))
        for _ in 0..<3 { app.swipeUp() }
        app.swipeDown()
        XCTAssertTrue(app.buttons["New chat"].waitForExistence(timeout: 20))
    }
}
