//
//  AccessibilityUITests+Presented.swift
//  OpenHikesUITests
//
//  The two presented screens the sweep never saw.
//
//  `AccessibilityUITests` audits the screens the app *navigates* to, and both
//  of these are reached by presenting something over one of them — which is
//  how they were missed. The map's audit covers "the map, the weather badge
//  and the sheet's search", and the badge is the *button*; the sheet it opens
//  is a separate presentation. The OpenHikes Pro screen is behind a row in
//  Settings, and the Settings audit ends at the screen the row is on.
//
//  Not a second test class — SwiftLint's `single_test_class` forbids one, and
//  a new class would also have to be added to the list of functional classes
//  `Scripts/run-ui-tests.sh` names. An extension keeps both facts unchanged,
//  exactly as `AccessibilityUITests+Community.swift` does: these are
//  `AccessibilityUITests` methods, they run in the `accessibility-ui-tests`
//  job with the rest, and `--suite AccessibilityUITests` still selects them.
//
//  A separate file from that one because the class itself has no room
//  under `type_body_length`, and these two do not belong under a header about
//  Community forms.
//

import XCTest

extension AccessibilityUITests {
    /// The OpenHikes Pro screen, which is the one that takes money, and so the
    /// one App Review is most likely to read.
    ///
    /// Most of it is `SubscriptionStoreView`'s, whose controls this app did
    /// not lay out, beside a restore button of the app's own.
    ///
    /// **Only for a hiker who has not subscribed.** A subscriber's row opens
    /// the App Store's sheet instead, and `ProSupportView` dismisses itself
    /// the moment the store answers
    /// (`SettingsUITests.testASubscribersProRowManagesTheSubscription`), so
    /// there is no other state for an audit to walk.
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
        // The restore button rather than the screen's own identifier. The
        // sheet exists before `SubscriptionStoreView` has laid its controls
        // out, and the controls are most of what there is here to audit — so
        // waiting on the container would sweep a screen that is still mostly
        // empty and report that it passed.
        XCTAssertTrue(
            element("pro-restore-button", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "Restore Purchases is drawn once the store screen has settled"
        )

        try audit(app)
    }

    /// The weather sheet, which the map's audit has only ever seen as a badge.
    ///
    /// Its regions — the temperature at its head, Apple Weather's mark and
    /// legal link, the hours, the days, the wind's compass and the tiles —
    /// are none of them reached by the map's sweep, because the badge is a
    /// button and the sheet is a presentation over it.
    ///
    /// #425 is why this is worth a case rather than an assumption: the wind
    /// was missing from that sheet and the functional suite had been red on
    /// it, which is the shape of thing that goes unnoticed on a screen
    /// nothing sweeps.
    ///
    /// `--ui-test-weather` is what makes it reachable at all — the real
    /// WeatherKit reading is a network answer no suite may wait on — and the
    /// gesture is the one
    /// `OpenHikesUITests.testTheWeatherBadgeOpensTheWholeReading` already
    /// makes.
    @MainActor
    func testWeatherDetailSheetPassesAccessibilityAudit() throws {
        let app = launchApp(arguments: ["--ui-test-weather"])

        tapWhenReady(element("weather-badge", in: app))
        XCTAssertTrue(
            element("weather-detail-conditions", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the audit is worth nothing against a sheet that has not drawn yet"
        )
        // The wind is below the hours and the days and the one #425 was
        // about, so it is what says the sheet is whole rather than opening.
        XCTAssertTrue(
            element("weather-detail-wind", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the rest of the reading should be on screen before it is swept"
        )

        try audit(app)
    }
}
