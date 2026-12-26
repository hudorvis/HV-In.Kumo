import XCTest

final class PurchaseUITests: XCTestCase {
    @MainActor
    func testLaunchRecoversFromStalledEntitlementLookup() {
        let app = XCUIApplication()
        app.launchEnvironment["INKUMO_EMPTY_STORE"] = "checking"
        app.launch()
        XCTAssertTrue(app.buttons["Purchase App"].waitForExistence(timeout: 25))
        XCTAssertTrue(app.buttons["Restore Purchases"].isHittable)
        XCTAssertTrue(app.buttons["Retry App Store"].isHittable)
        XCTAssertFalse(app.buttons["Start Free Trial"].exists)
        XCTAssertFalse(app.buttons["Connect to Kumo"].exists)
        app.terminate()
    }

    @MainActor
    func testMissingCatalogueOnFirstLaunchAndAfterExpiry() {
        for state in ["fresh", "expired"] {
            let app = XCUIApplication()
            app.launchEnvironment["INKUMO_EMPTY_STORE"] = state
            app.launch()
            let buy = app.buttons["Purchase App"]
            XCTAssertTrue(buy.waitForExistence(timeout: 15))
            XCTAssertTrue(buy.isHittable)
            XCTAssertEqual(app.buttons["Start Free Trial"].exists, state == "fresh")
            XCTAssertTrue(app.buttons["Restore Purchases"].isHittable)
            XCTAssertTrue(app.buttons["Retry App Store"].isHittable)
            buy.tap()
            XCTAssertTrue(app.staticTexts["The App Store is unavailable."].waitForExistence(timeout: 5))
            XCTAssertTrue(buy.isHittable)
            app.buttons["Retry App Store"].tap()
            XCTAssertTrue(app.buttons["Restore Purchases"].isHittable)
            app.terminate()
        }
    }
}
