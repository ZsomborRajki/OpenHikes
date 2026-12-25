//
//  AccessibilityUITests.swift
//  OpenHikesUITests
//
//  The accessibility audit, run once per screen: it sees only what is on screen
//  at the time, so a screen with no test here has no coverage at all.
//
//  Clipped text, contrast and Dynamic Type are left out; the argument for each
//  exclusion is in `AccessibilityAuditSupport.swift`. What an audit cannot
//  know, such as which row is the selected one, is
//  ``AccessibilityLabelUITests``', unless a test here has the screen up anyway.
//

import XCTest

nonisolated final class AccessibilityUITests: XCTestCase {
    /// The first screen: the map, the weather badge and the sheet's search row,
    /// two of whose controls are glyph-only buttons.
    @MainActor
    func testMapAndSheetPassAccessibilityAudit() throws {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-weather",
            ]
        )
        awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app)
        XCTAssertTrue(
            element("weather-badge", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the badge is drawn only once there is a reading, and an audit sees only what is drawn"
        )

        try audit(app)
    }

    @MainActor
    func testHikeDetailPassesAccessibilityAudit() throws {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )
        openHikeDetail(in: app)
        XCTAssertTrue(
            element("elevation-chart", in: app)
                .waitForExistence(timeout: UITestTimeout.existence)
        )

        try audit(app)
    }

    /// Settings' menu and the pages behind it, one audit each.
    @MainActor
    func testSettingsPassesAccessibilityAudit() throws {
        let app = launchApp()
        openSettings(in: app)
        try audit(app)

        for page in SettingsPage.alwaysListed {
            pushSettingsPage(page, in: app)
            try audit(app)
            popScreen(in: app)
            XCTAssertTrue(
                app.navigationBars["Settings"].waitForExistence(timeout: UITestTimeout.navigation),
                "back from \(page.title) is the menu"
            )
        }
    }

    /// *Map Modes*: the cards, the selected map's summary and the credits along
    /// its foot. The selected card is marked by a ring, which VoiceOver cannot
    /// see, so its trait is asserted as well.
    @MainActor
    func testMapModesPassesAccessibilityAudit() throws {
        let app = launchApp()
        openMapModes(in: app)
        XCTAssertTrue(
            element("tile-attribution", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the audit is worth nothing against a sheet that has not drawn its credits yet"
        )
        XCTAssertTrue(
            element("provider-row-osm", in: app).isSelected,
            "the map being drawn, the default one, should report as selected"
        )

        try audit(app)
    }

    /// The published hikes list: rows of somebody else's titles, distances and
    /// credits.
    @MainActor
    func testCommunityListPassesAccessibilityAudit() throws {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        // The map can settle twice, and a bare wait does not ask again when it
        // does.
        XCTAssertTrue(
            awaitCommunityAnswer(communityRow(titled: SeededHike.ridgeTitle, in: app), in: app),
            "the audit is worth nothing against a list that has not answered yet"
        )

        try audit(app)
    }

    /// The preview: a chart, a grid of stats, a strip of a stranger's
    /// photographs and the moderation actions.
    @MainActor
    func testCommunityPreviewPassesAccessibilityAudit() throws {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)
        XCTAssertTrue(
            element("community-import-button", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the preview should have finished loading before it is swept"
        )

        try audit(app)
    }

    /// The publish form: a display name to type, the disclosure footer, the
    /// photo count, and the button that sends a hike to a database everybody
    /// reads.
    @MainActor
    func testCommunityShareFormPassesAccessibilityAudit() throws {
        let app = launchCommunity(
            scenario: .seeded,
            extraArguments: ["--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )
        openHikeDetail(in: app)
        tapWhenReady(element("community-share-button", in: app))
        XCTAssertTrue(
            element("community-author-field", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the audit is worth nothing against a form that has not drawn yet"
        )

        try audit(app)
    }

    /// The report form: a reason picker, a note, and the commitment footer.
    /// Sending is not driven, because the mail composer is another process.
    @MainActor
    func testCommunityReportFormPassesAccessibilityAudit() throws {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)
        tapWhenReady(element("community-actions-menu", in: app))
        tapWhenReady(element("community-report-button", in: app))
        XCTAssertTrue(
            element("community-report-reason", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the report form should have asked its question before it is swept"
        )

        try audit(app)
    }

    /// The page of blocked hikers, and Settings' menu with its row on it. Both
    /// are there only while somebody is blocked, so one author is blocked
    /// first.
    @MainActor
    func testBlockedHikersSectionPassesAccessibilityAudit() throws {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        blockAuthor(ofHikeTitled: SeededHike.ridgeTitle, leaving: SeededHike.lakeTitle, in: app)

        openSettings(in: app)
        XCTAssertTrue(
            element(SettingsPage.blocked.rawValue, in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "a device with a blocked author should list Blocked on Settings' menu"
        )
        try audit(app)

        pushSettingsPage(.blocked, in: app)
        let unblockAll = element("unblock-everyone", in: app)
        XCTAssertTrue(
            scrollUntilVisible(unblockAll, in: app),
            "the page should offer the way back for everybody on it"
        )

        try audit(app)
    }

    /// The photo strip and the gallery it opens. A tile is a picture and
    /// nothing else, so its label is all that tells one from the next, and the
    /// gallery's bar is nothing but glyphs.
    @MainActor
    func testPhotoGalleryIsReadable() throws {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-seed-photos=2",
            ]
        )
        openHikeDetail(in: app)

        let strip = element("hike-photo-strip", in: app)
        XCTAssertTrue(
            scrollIntoView(strip, in: app),
            "a hike with photos should show the strip they live on"
        )
        let tile = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Photo 1 of 2"))
            .firstMatch
        XCTAssertTrue(
            tile.waitForExistence(timeout: UITestTimeout.existence),
            "a tile should say which photo of how many it is"
        )
        try audit(app)

        tile.tap()
        XCTAssertTrue(
            element("photo-viewer", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation)
        )
        XCTAssertEqual(
            element("photo-delete-button", in: app).label,
            "Delete photo",
            "a trash glyph is not a label"
        )
        XCTAssertEqual(
            element("photo-show-on-map-button", in: app).label,
            "Show where this photo was taken",
            "nor is a map glyph"
        )
        XCTAssertEqual(
            element("photo-gallery-back-button", in: app).label,
            "Back",
            "the way out is a glyph too"
        )

        try audit(app)
    }

    /// The photo-discovery sheet, a grid of pictures. A cell's label has to say
    /// when the photograph was taken and on what evidence it was placed,
    /// because that is what a hiker decides on. Under limited access, which
    /// adds a sentence and a button to the grid.
    @MainActor
    func testPhotoDiscoveryIsReadable() throws {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-photo-library=3",
                "--ui-test-shared-library-photos=2",
            ]
        )
        openHikeDetail(in: app)

        let discover = element("photo-discovery-button", in: app)
        XCTAssertTrue(
            scrollIntoView(discover, in: app),
            "a hike with a timed route should offer to look for photos of it"
        )
        XCTAssertEqual(
            discover.label,
            "Find Photos of This Hike",
            "a magnifying glass is not a label"
        )
        discover.tap()

        XCTAssertTrue(
            element("photo-discovery-grid", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the matches should be offered for review"
        )
        let cell = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Photo taken at"))
            .firstMatch
        XCTAssertTrue(
            cell.waitForExistence(timeout: UITestTimeout.existence),
            "a cell should say when its photo was taken and how it was placed"
        )
        XCTAssertTrue(
            cell.isSelected,
            "results arrive selected, and a tint is not something VoiceOver "
                + "can see: the trait is what says so"
        )

        XCTAssertTrue(
            element("photo-discovery-select-more-button", in: app).exists,
            "a grid of the shared photos should offer to share more"
        )

        try audit(app)
    }

    /// The empty state, whose sentences have glyphs in them: a symbol speaks as
    /// nothing, so each line carries a label naming the button it points at.
    @MainActor
    func testEmptyStateIsReadable() throws {
        let app = launchApp(arguments: ["--ui-test-expanded-sheet"])

        let importPrompt = app.staticTexts[
            "Have a GPX file? Tap the Import GPX file button to import it."
        ]
        XCTAssertTrue(
            importPrompt.waitForExistence(timeout: UITestTimeout.existence),
            "the glyph in the sentence has to be spoken as the button it is"
        )
        XCTAssertTrue(
            app.staticTexts[
                "Tap the Record a hike button on the map to record a hike, "
                    + "or the Make a trail button to draw a trail."
            ].exists
        )
        XCTAssertEqual(
            element("import-gpx-button", in: app).label,
            "Import GPX file",
            "and the button it names has to answer to that name"
        )
        XCTAssertEqual(
            element("record-hike-button", in: app).label,
            "Record a hike"
        )
        XCTAssertEqual(
            element("map-trail-maker-button", in: app).label,
            "Make a trail"
        )

        try audit(app)
    }

}

// MARK: - The trail maker

extension AccessibilityUITests {
    /// The trail maker: a travel-mode tray, a switch, and a list of stops under
    /// a running length, time and climb.
    ///
    /// Swept with a line already drawn, because the points, the figures and the
    /// footer that explains the map's gestures are absent from an empty one.
    @MainActor
    func testTrailMakerPassesAccessibilityAudit() throws {
        let (app, map) = launchTrailMaker(arguments: ["--ui-test-expanded-sheet"])
        drawTrailPoints(Self.trailSpots, on: map, in: app)
        XCTAssertTrue(
            element("trail-draft-length", in: app).exists,
            "the audit is worth nothing against a header with no figures on it"
        )

        try audit(app)
    }

    /// The place sheet, over the maker.
    @MainActor
    func testTrailPlaceSheetPassesAccessibilityAudit() throws {
        let (app, map) = launchTrailMaker(arguments: ["--ui-test-expanded-sheet"])
        drawTrailPoints(Array(Self.trailSpots.prefix(2)), on: map, in: app)
        dropPin(at: Self.trailSpots[2], on: map)
        XCTAssertTrue(
            element("trail-place-sheet", in: app).waitForExistence(
                timeout: UITestTimeout.navigation
            ),
            "a press on the map should open the place sheet"
        )

        try audit(app)
    }
}
