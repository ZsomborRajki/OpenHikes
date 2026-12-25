//
//  AccessibilityUITests+Presented.swift
//  OpenHikesUITests
//
//  The screens that are presented over the map or over Settings: OpenHikes Pro
//  and the weather sheet.
//

import XCTest

extension AccessibilityUITests {
    /// The OpenHikes Pro screen, opened from its row in Settings.
    ///
    /// Only as somebody without a subscription sees it. A subscriber's row
    /// opens the App Store's sheet instead, and `ProSupportView` dismisses
    /// itself for one.
    @MainActor
    func testProSupportScreenPassesAccessibilityAudit() throws {
        let app = launchApp()

        element("settings-button", in: app).tap()
        XCTAssertTrue(
            element("settings-screen", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation)
        )
        let pro = element("settings-pro-row", in: app)
        XCTAssertTrue(
            scrollIntoView(pro, in: app),
            "Settings should offer OpenHikes Pro on its menu"
        )
        pro.tap()

        XCTAssertTrue(
            element("pro-support-screen", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation),
            "the audit is worth nothing against a screen that has not drawn yet"
        )
        XCTAssertTrue(
            element("pro-restore-button", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "Restore Purchases should be available even without a product"
        )
        // An audit would also pass if either link went missing.
        for identifier in ["pro-terms-link", "pro-privacy-link"] {
            let link = app.links[identifier]
            guard waitUntil(timeout: UITestTimeout.existence, { isReachable(link, in: app) }) else {
                XCTFail("The subscription screen should offer \(identifier)")
                continue
            }
            XCTAssertGreaterThanOrEqual(link.frame.height, 44, identifier)
        }

        try audit(app)
    }

    /// The weather sheet, down to the wind. `--ui-test-weather` stands in for
    /// the reading.
    @MainActor
    func testWeatherDetailSheetPassesAccessibilityAudit() throws {
        let app = launchApp(arguments: ["--ui-test-weather"])

        tapWhenReady(element("weather-badge", in: app))
        XCTAssertTrue(
            element("weather-detail-conditions", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the audit is worth nothing against a sheet that has not drawn yet"
        )
        // Below the hours and the days, so the sheet is whole once it is there.
        XCTAssertTrue(
            element("weather-detail-wind", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the rest of the reading should be on screen before it is swept"
        )

        try audit(app)
    }
}
