//
//  AccessibilityUITests.swift
//  OpenHikesUITests
//
//  The sweep, run once per screen.
//
//  `performAccessibilityAudit` walks the live element tree and reports
//  unlabelled controls, conflicting traits, text no element stands for and hit
//  regions too small to reach — the class of regression that arrives quietly,
//  in a view nobody thought to re-check. Clipped text, contrast and Dynamic
//  Type are left out, so nothing here covers them. It is per screen rather than
//  once because it only ever sees what is on screen at the time, which is why
//  a screen with no test here has no coverage at all.
//
//  What the audit cannot know — that a tile-provider row is *the selected*
//  one, that the elevation graph reads out the point under the tracker — is
//  asserted in ``AccessibilityLabelUITests`` instead. The exclusions, and the
//  argument for each, live in `AccessibilityAuditSupport.swift`.
//
//  Out-of-process, so nothing here can import the app; screens are reached
//  with the same launch arguments and helpers the functional tests use (see
//  `UITestSupport.swift`).
//

import XCTest

nonisolated final class AccessibilityUITests: XCTestCase {
    /// The first screen: the map, the weather badge and the sheet's search
    /// row. Element detection is the check that matters most here, since two
    /// of the controls are glyph-only buttons.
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

    @MainActor
    func testSettingsPassesAccessibilityAudit() throws {
        let app = launchApp()
        openSettings(in: app)

        try audit(app)
    }

    /// The pages behind Settings' menu, one audit each.
    ///
    /// The switches, their footers, the storage amounts and the links were
    /// all on the one screen the audit above swept. They are a push away from
    /// it now, and an audit only sees what is on screen.
    @MainActor
    func testSettingsPagesPassAccessibilityAudit() throws {
        let app = launchApp()
        openSettings(in: app)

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

    /// *Map Modes*: the cards, the selected map's summary and the credits
    /// along its foot, which the Settings audit swept while they were there.
    @MainActor
    func testMapModesPassesAccessibilityAudit() throws {
        let app = launchApp()
        openMapModes(in: app)
        XCTAssertTrue(
            element("tile-attribution", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the audit is worth nothing against a sheet that has not drawn its credits yet"
        )

        try audit(app)
    }

    /// The published hikes list, which no audit had ever seen.
    ///
    /// ``OpenHikesModel/makeCommunityTransport(retryDeadline:)`` hands back
    /// `nil` for a test launch, so the picker, the list and everything behind
    /// them were absent from every sweep in this file — a screen full of
    /// somebody else's titles, distances and credits, shipped without once
    /// being read the way a screen reader reads it.
    /// `--ui-test-community=seeded` is what makes it reachable; see
    /// ``SeededCommunityTransport``.
    @MainActor
    func testCommunityListPassesAccessibilityAudit() throws {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        // The same wait `openCommunityHike` makes, for the same reason: the map
        // can settle twice, and a list waited for through the second settle is
        // a list that never answers. A bare `waitForExistence` here is what
        // made this the audit that fails on a busy machine — and it failed
        // saying the list had not answered, which was true and not the fault
        // of anything it was about to audit.
        XCTAssertTrue(
            awaitCommunityAnswer(communityRow(titled: SeededHike.ridgeTitle, in: app), in: app),
            "the audit is worth nothing against a list that has not answered yet"
        )

        try audit(app)
    }

    /// The preview, which is the densest screen in the feature: a chart, a
    /// grid of stats, a strip of a stranger's photographs and two moderation
    /// actions, all about a hike the hiker does not own yet.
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

    /// The publish form, which is the consequential one.
    ///
    /// A text field the hiker types a display name into, the disclosure footer
    /// `CommunityShareDisclosureTests` pins the wording of, the photo count,
    /// and a button that sends a hike to a database every other user reads.
    /// Nothing else in the app is a form of comparable consequence, and it had
    /// never been swept: the two community audits that existed covered the
    /// list and the preview, both of which are screens to *read*.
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

    /// The report form: a reason picker, a free-text note, and the commitment
    /// footer.
    ///
    /// One half of the Guideline 1.2 pair, and the half a reviewer is most
    /// likely to open. It is also the only test that opens the form, and
    /// sending is deliberately not driven: the handoff is a system mail
    /// composer, which is another process.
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

    /// Settings *with* a blocked author in it.
    ///
    /// ``BlockedHikersRow`` is absent rather than empty for anybody who has
    /// never blocked anyone, which is right for the menu and means
    /// `testSettingsPagesPassAccessibilityAudit` walks a Settings that never
    /// lists its page. The page's rows — a name, a date and an Unblock
    /// control each — are audited here, and the menu with its row on it.
    /// Blocking one author first is the whole difference.
    @MainActor
    func testBlockedHikersSectionPassesAccessibilityAudit() throws {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)
        tapWhenReady(element("community-actions-menu", in: app))
        tapWhenReady(element("community-block-button", in: app))
        tapWhenReady(element("community-block-confirm", in: app))
        // Bern's hike is half of this wait, and it is the half that makes the
        // other half mean anything. A row's *absence* is also what the screen
        // looks like from behind the detail sheet the block is taken from —
        // the list is not in the hierarchy at all there — so waiting on the
        // ridge alone passes the instant the sheet is tapped, before the block
        // has landed and before the pop that would apply it. The rest of the
        // test then audits a Settings screen with no Blocked section in it and
        // reports a missing section, which is exactly what this failed as on a
        // busy machine. The lake row is the one a block on Anna leaves behind:
        // waiting for it says the list is back, and only then does the ridge
        // being gone say a block was applied to it.
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) {
                communityRow(titled: SeededHike.lakeTitle, in: app).exists
                    && !communityRow(titled: SeededHike.ridgeTitle, in: app).exists
            },
            "the section is drawn from a block, so the block has to have landed"
        )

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

    /// The photo strip and the viewer it opens, seeded because the Simulator
    /// has no camera.
    ///
    /// A tile is a picture and nothing else, so its label is the only thing
    /// distinguishing one from the next; the viewer's bar is nothing but
    /// glyphs, all unnamed without help.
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

    /// The photo-discovery sheet, which is a grid of pictures and nothing else.
    ///
    /// A cell has no text in it, so its label is the whole of what separates
    /// one photograph from the next — and it has to say more than "photo": when
    /// it was taken and on what evidence it was placed, because that is what a
    /// hiker is deciding on when they tick it. The audit is run over the grid
    /// rather than only over the button that opens it, since a screen reached
    /// through a modal is a screen a sweep otherwise never sees.
    @MainActor
    func testPhotoDiscoveryIsReadable() throws {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-photo-library=3",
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

        try audit(app)
    }

    /// The empty state, which is a screen made almost entirely of glyphs
    /// interpolated into sentences.
    ///
    /// "Tap ⬇️ to import it" contributes nothing spoken where the
    /// symbol is, so each line carries a rewritten label naming the button it
    /// points at. This is also the only screen a first launch shows, which
    /// makes it the worst one to leave unreadable.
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

/// In an extension for the reason ``OpenHikesView``'s own halves are: the
/// class above is at the body length the linter allows, and an extension is
/// not counted against it. The split is by feature rather than by size — every
/// screen below belongs to #607's maker.
extension AccessibilityUITests {
    /// The trail maker, which is the densest screen the app has added since
    /// the community preview: a travel-mode tray, a switch, a list of stops
    /// with a running length, time and climb on its header, and Save and the
    /// ✕ sharing one pill — over a map that is simultaneously a drawing
    /// canvas.
    ///
    /// It is swept with a line already drawn, because nearly all of it is
    /// absent from an empty one: the points, the figures and the footer that
    /// explains the two map gestures appear only once there is something to
    /// edit.
    @MainActor
    func testTrailMakerPassesAccessibilityAudit() throws {
        let app = launchApp(arguments: ["--ui-test-expanded-sheet"])
        let map = element("trail-map", in: app)
        XCTAssertTrue(map.waitForExistence(timeout: UITestTimeout.navigation))

        openTrailMaker(in: app)
        drawTrailPoints(Self.drawnPoints, on: map, in: app)
        XCTAssertTrue(
            element("trail-draft-length", in: app).exists,
            "the audit is worth nothing against a header with no figures on it"
        )

        try audit(app)
    }

    /// And the place sheet, which is a sheet *over* that canvas — so a sweep of
    /// the screen behind it never sees the card a press on the map opens.
    @MainActor
    func testTrailPlaceSheetPassesAccessibilityAudit() throws {
        let app = launchApp(arguments: ["--ui-test-expanded-sheet"])
        let map = element("trail-map", in: app)
        XCTAssertTrue(map.waitForExistence(timeout: UITestTimeout.navigation))

        openTrailMaker(in: app)
        drawTrailPoints(Array(Self.drawnPoints.prefix(2)), on: map, in: app)
        dropPin(at: Self.drawnPoints[2], on: map)
        XCTAssertTrue(
            element("trail-place-sheet", in: app).waitForExistence(
                timeout: UITestTimeout.navigation
            ),
            "a press on the map should open the place sheet"
        )

        try audit(app)
    }

    /// Three presses well inside the map, spread far enough apart that no two
    /// of them land on the same coordinate at any plausible zoom, and high enough
    /// to stay clear of the sheet at every detent — the same offsets
    /// ``TrailMakerUITests`` draws with.
    private static let drawnPoints: [CGVector] = [
        CGVector(dx: 0.45, dy: 0.20),
        CGVector(dx: 0.65, dy: 0.30),
        CGVector(dx: 0.50, dy: 0.42),
    ]
}
