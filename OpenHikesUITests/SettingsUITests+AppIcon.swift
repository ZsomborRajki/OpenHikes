//
//  SettingsUITests+AppIcon.swift
//  OpenHikesUITests
//
//  *App Icon* in Settings, for a hiker with OpenHikes Pro and for one without.
//  The icon is kept in memory in every launch here (`SeededAppIcon`), so the
//  simulator's own never changes.
//

import XCTest

extension SettingsUITests {
    /// A locked icon leads to the subscription, and is not worn.
    @MainActor
    func testALockedIconOpensOpenHikesPro() {
        let app = launchApp()
        openSettingsPage(.appIcon, in: app)

        let standard = element("app-icon-AppIcon", in: app)
        let alpenglow = element("app-icon-AppIconAlpenglow", in: app)
        XCTAssertTrue(alpenglow.waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertTrue(standard.isSelected, "a new hiker wears the standard icon")

        alpenglow.tap()
        XCTAssertTrue(
            element("pro-support-screen", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "a locked icon should open the subscription's screen"
        )
        XCTAssertFalse(alpenglow.isSelected, "an icon is not worn without the subscription")
    }

    @MainActor
    func testASubscriberChangesTheIcon() {
        let app = launchApp(arguments: ["--ui-test-pro-subscription"])
        openSettingsPage(.appIcon, in: app)

        let standard = element("app-icon-AppIcon", in: app)
        let pixelHiker = element("app-icon-AppIconPixelHiker", in: app)
        XCTAssertTrue(scrollIntoView(pixelHiker, in: app), "every icon is on the page")
        pixelHiker.tap()
        XCTAssertTrue(waitUntil { pixelHiker.isSelected }, "the icon that was tapped is worn")

        popScreen(in: app)
        expectLabel(
            element(SettingsPage.appIcon.rawValue, in: app),
            contains: "Pixel Hiker",
            "the menu's row says which icon is worn"
        )

        pushSettingsPage(.appIcon, in: app)
        standard.tap()
        XCTAssertTrue(waitUntil { standard.isSelected }, "the standard icon comes back")
    }
}
