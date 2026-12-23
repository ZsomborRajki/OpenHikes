//
//  AccessibilityUITests+Share.swift
//  OpenHikesUITests
//
//  A walk's summary and its share card, and the full-screen gallery on the
//  community share form.
//
//  A box on the card can be moved without a finger through its named actions,
//  which no XCUI API lists or performs: those are `WalkShareStepTests`'.
//

import XCTest

extension AccessibilityUITests {
    /// A walk's summary: how much of the trail was hiked, over its graph, the
    /// walk's figures and the hike's photographs.
    @MainActor
    func testWalkSummaryPassesAccessibilityAudit() throws {
        let app = launchWalkShare()
        openWalkSummary(in: app)
        XCTAssertTrue(
            element("elevation-chart", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the summary leads with the trail's profile"
        )
        try audit(app)

        XCTAssertTrue(
            scrollIntoView(element("hike-photo-strip", in: app), in: app),
            "the hike's photographs are at the foot of the summary"
        )
        try audit(app)
    }

    /// The card as a first one opens: its shape and its layout in the bar, the
    /// figures selected with their options beside them, and the strip of
    /// pictures under it.
    @MainActor
    func testWalkShareCardPassesAccessibilityAudit() throws {
        let app = launchWalkShare()
        openWalkShare(in: app)
        XCTAssertTrue(
            element("walk-share-controls", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "a first card opens with the figures' options up"
        )

        try audit(app)

        tapWhenReady(app.buttons["walk-share-layout"])
        XCTAssertTrue(
            app.buttons["walk-share-reset"].waitForExistence(timeout: UITestTimeout.existence),
            "Layout opens a menu of the boxes and the way back"
        )
        try audit(app)
    }

    /// The card editor, once with each box's bar up and once with the stats
    /// box's *Figures* menu open over it.
    ///
    /// The route box first: a tap selects whichever box it lands on, so this
    /// order never has to put a bar away.
    @MainActor
    func testWalkShareEditorPassesAccessibilityAudit() throws {
        let app = launchWalkShare()
        let stats = openWalkShare(in: app)
        let controls = element("walk-share-controls", in: app)

        walkShareBox(.route, in: app).tap()
        XCTAssertTrue(
            element("walk-share-line-color", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the route box's bar carries the line's colour"
        )
        XCTAssertTrue(app.buttons["walk-share-line-color-white"].isSelected, "a first card's line is white")
        try audit(app)

        stats.tap()
        let figures = element("walk-share-figures", in: app)
        XCTAssertTrue(figures.waitForExistence(timeout: UITestTimeout.existence), "the stats box's bar carries Figures")
        XCTAssertTrue(controls.exists)
        // The box prints "AVG SPEED", and is read with the name in full.
        let spoken = stats.value as? String ?? ""
        XCTAssertTrue(spoken.contains("Average Speed"), "the box reads its average in full, got \"\(spoken)\"")
        XCTAssertFalse(spoken.contains("Avg Speed"), "got \"\(spoken)\"")
        try audit(app)

        figures.tap()
        // A menu's toggles are buttons, their state carried as `.isSelected`.
        XCTAssertTrue(
            app.buttons["Distance"].waitForExistence(timeout: UITestTimeout.existence),
            "Figures opens a menu of the figures the box can print"
        )
        // A control's spoken name is the one it shows, so the menu spells it out.
        XCTAssertTrue(app.buttons["Average Speed"].exists, "the menu names the average in full")
        XCTAssertTrue(app.buttons["Date"].exists, "and offers the date, which is printed under the name")
        try audit(app)
    }

    /// *View Photos* on the community share form: a page per photograph, the
    /// next and previous buttons, and the control that leaves a picture out.
    @MainActor
    func testCommunityShareGalleryPassesAccessibilityAudit() throws {
        let app = launchCommunity(
            scenario: .seeded,
            extraArguments: [
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-seed-photos=3",
            ]
        )
        openHikeDetail(in: app)
        tapWhenReady(element("community-share-button", in: app))
        scrollToTap(element("community-share-view-photos", in: app), in: app)
        XCTAssertTrue(
            app.navigationBars["1 of 3"].waitForExistence(timeout: UITestTimeout.navigation),
            "View Photos should open the gallery at the first photograph"
        )
        XCTAssertTrue(
            element("community-share-photo-toggle", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the audit is worth nothing against a page that has not drawn yet"
        )

        try audit(app)
    }
}
