import XCTest
import UIKit

final class NavigationUITests: XCTestCase {
    func testOfflineInteractivePageExamples() {
        let app = XCUIApplication()
        app.launch()
        app.openFromMenu("library")
        let pages = app.buttons["libraryFilter-pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 10))
        pages.tap()
        let examples = app.buttons["interactiveExamples"]
        XCTAssertTrue(examples.waitForExistence(timeout: 10))
        examples.tap()
        // WebKit exposes aria-pressed controls as toggle buttons on some runtimes.
        func control(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        let diagram = control("Diagram")
        guard diagram.waitForExistence(timeout: 45) else {
            capture(app, "Missing diagram control")
            return XCTFail(app.debugDescription)
        }
        diagram.tap()
        let add = control("Add review")
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(control("Remove review").waitForExistence(timeout: 10))
        let graph = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Review to Release")).firstMatch
        XCTAssertTrue(graph.waitForExistence(timeout: 10))
        capture(app, "Offline diagram after inserting a review")
    }

    func testDefaultNavigationWorksWithoutAHost() {
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.buttons["Menu"].waitForExistence(timeout: 10))
        app.buttons["New chat"].tap()
        XCTAssertFalse(app.buttons["attachRepository"].exists, "A fresh chat starts with the assistant, without a repository prompt")
        capture(app, "General assistant home")
        XCTAssertFalse(app.tabBars.firstMatch.exists, "Chat is the only screen; everything else opens from the menu")
        app.buttons["Menu"].tap()
        XCTAssertTrue(app.buttons["menu-models"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["menu-connections"].exists)
        XCTAssertFalse(app.buttons["menu-hostWorkspace"].exists)
        XCTAssertFalse(app.buttons["menu-hostApprovals"].exists)
        // Six rows: the studios moved into Apps and About into Customize.
        for row in ["library", "apps", "projects", "scheduled", "customize"] {
            XCTAssertTrue(app.buttons["menu-\(row)"].exists, "menu-\(row)")
        }
        for moved in ["images", "videos", "carousels", "decide", "about"] {
            XCTAssertFalse(app.buttons["menu-\(moved)"].exists, "menu-\(moved) should live elsewhere now")
        }
        capture(app, "On-device default menu")
        app.buttons["menu-scheduled"].tap()
        XCTAssertTrue(app.staticTexts["scheduledEmpty"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.buttons["Menu"].tap()
        app.buttons["menu-connections"].tap()
        XCTAssertTrue(app.navigationBars["Connections"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Choose a local model"].exists)
        XCTAssertTrue(app.buttons["openGitHubRepository"].exists)
        capture(app, "Local model and repository connections")
        app.buttons["Choose a local model"].tap()
        XCTAssertTrue(app.buttons["Download Bonsai 2 · 4B"].waitForExistence(timeout: 10))
    }

    private func verifyVisibleSolid(_ app: XCUIApplication) {
        let view = app.descendants(matching: .any)["solidRendered"].firstMatch
        guard view.waitForExistence(timeout: 12) else { return XCTFail("No rendered model") }
        var rgba = [UInt8](repeating: 0, count: 64 * 64 * 4)
        guard let image = view.screenshot().image.cgImage else { return XCTFail("Missing viewport screenshot") }
        rgba.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 64, height: 64, bitsPerComponent: 8,
                                    bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        var colored = 0
        for offset in stride(from: 0, to: rgba.count, by: 4) {
            let red = Int(rgba[offset])
            let green = Int(rgba[offset + 1])
            let blue = Int(rgba[offset + 2])
            if green - red > 35 && blue - red > 30 { colored += 1 }
        }
        XCTAssertGreaterThan(colored, 100, "The model viewport appears blank")
    }

    func testCreateSolidAndOpenSTLExport() throws {
        throw XCTSkip("3D CAD and STL export are held for 1.2 (Release12Features.roomPlanAnd3D)")
        let app = XCUIApplication()
        app.launch()
        app.openFromMenu("library")
        let designs = app.buttons["libraryFilter-designs"]
        XCTAssertTrue(designs.waitForExistence(timeout: 10))
        designs.tap()
        let start = app.buttons["startSolid"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        XCTAssertTrue(app.staticTexts["solidDimensions"].waitForExistence(timeout: 15))
        verifyVisibleSolid(app)
        capture(app, "Solid plate with through hole")
        let dimensions = app.staticTexts["solidDimensions"]
        let original = dimensions.label
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Box 1")).firstMatch.tap()
        let width = app.sliders["Width"].firstMatch
        XCTAssertTrue(width.waitForExistence(timeout: 5))
        width.adjust(toNormalizedSliderPosition: 0.75)
        let updated = NSPredicate(format: "exists == true AND label != %@", original)
        expectation(for: updated, evaluatedWith: dimensions)
        waitForExpectations(timeout: 10)
        verifyVisibleSolid(app)
        capture(app, "Plate after adjusting width")
        app.buttons["solidExport"].tap()
        let export = app.buttons["Export STL"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        export.tap()
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 15))
        capture(app, "Binary STL export")
    }

    func testHostControlsAppearOnlyWhileConnectedAndDisconnectReturnsToConnections() {
        let app = XCUIApplication(); app.launchArguments = ["--connected-host-fixture"]; app.launch()
        XCTAssertTrue(app.buttons["Menu"].waitForExistence(timeout: 10))
        app.openFromMenu("connections")
        let workspace = app.buttons["hostWorkspace"]
        for _ in 0..<6 where !(workspace.exists && workspace.isHittable) { app.swipeUp() }
        XCTAssertTrue(app.buttons["hostApprovals"].exists)
        workspace.tap()
        XCTAssertTrue(app.staticTexts["Commands execute on the connected host."].waitForExistence(timeout: 5))
        capture(app, "Connected host workspace - UI fixture")
        app.navigationBars.buttons["Disconnect"].tap()
        XCTAssertTrue(app.navigationBars["Connections"].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        app.buttons["Menu"].tap()
        app.buttons["menu-connections"].tap()
        XCTAssertTrue(app.navigationBars["Connections"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["hostWorkspace"].exists)
        capture(app, "Disconnected host returns to connections")
    }

    func testPhoneReportOpensFromAboutWithDeviceFacts() {
        let app = XCUIApplication(); app.launch()
        app.openFromMenu("about")
        let open = app.buttons["openPhoneReport"]
        for _ in 0..<6 where !(open.exists && open.isHittable) { app.swipeUp() }
        open.tap()
        let text = app.staticTexts["phoneReportText"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertTrue(text.label.hasPrefix("Keel phone report"), text.label)
        XCTAssertTrue(text.label.contains("Device: "), text.label)
        XCTAssertTrue(text.label.contains("Chat replies ("), text.label)
        XCTAssertTrue(app.buttons["copyPhoneReport"].exists)
        capture(app, "Phone report")
    }

    func testAboutScreenShowsVersionAndBundledLicenses() {
        let app = XCUIApplication(); app.launch()
        app.openFromMenu("about")
        XCTAssertTrue(app.navigationBars["About Keel"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["aboutAppVersion"].waitForExistence(timeout: 5))
        let privacy = app.descendants(matching: .any)["openPrivacyPolicy"]
        for _ in 0..<4 where !(privacy.exists && privacy.isHittable) { app.swipeUp() }
        XCTAssertTrue(privacy.exists && privacy.isHittable)
        capture(app, "About Keel privacy link")
        let notices = app.buttons["openThirdPartyNotices"]
        for _ in 0..<6 where !(notices.exists && notices.isHittable) { app.swipeUp() }
        XCTAssertTrue(notices.exists && notices.isHittable)
        capture(app, "About Keel screen")
        notices.tap()
        let text = app.staticTexts["licenseDocumentText"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertTrue(text.label.contains("llama.cpp"))
        capture(app, "Bundled third-party notices")
        app.navigationBars.buttons.firstMatch.tap()
        let support = app.descendants(matching: .any)["openKeelSupport"]
        for _ in 0..<6 where !(support.exists && support.isHittable) { app.swipeUp() }
        XCTAssertTrue(support.exists && support.isHittable)
        capture(app, "About Keel support link")
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name; image.lifetime = .keepAlways; add(image)
    }
}
