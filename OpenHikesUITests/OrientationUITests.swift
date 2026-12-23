//
//  OrientationUITests.swift
//  OpenHikesUITests
//
//  The app with the phone on its side, where it draws a side panel beside the
//  map. A sheet left to adapt goes full screen at a compact height, its detents
//  ignored, and there is then no map.
//
//  So what is asserted is mostly frames.
//

import XCTest

nonisolated final class OrientationUITests: XCTestCase {
    /// How many swipes the share form gets to bring *View Photos* into
    /// reach. A landscape window shows two rows of it at a time.
    private static let formSwipes = 6

    /// How far under *Search this area* the weather badge may sit before it is
    /// no longer directly under it. Generous: the badge asks for a few points,
    /// and this catches a drop the height of a Dynamic Island.
    private static let maximumBadgeGapUnderThePill: CGFloat = 24

    /// How far above the bottom of the window the credit line may sit in
    /// landscape: room for the line and its spacing, and nothing like a sheet's
    /// height.
    private static let maximumCreditLineLift: CGFloat = 80

    /// Landscape puts the map beside the sheet's contents, and portrait puts
    /// the sheet back over it.
    @MainActor
    func testLandscapeKeepsTheMapVisibleBesideTheSheet() {
        let app = launchUpright()
        let map = element("trail-map", in: app)
        XCTAssertTrue(
            map.waitForExistence(timeout: UITestTimeout.navigation),
            "the map should be up before the device is turned"
        )
        let sheet = element("map-sheet", in: app)
        XCTAssertTrue(sheet.waitForExistence(timeout: UITestTimeout.navigation))

        turn(app, to: .landscapeLeft)

        XCTAssertTrue(map.exists, "the map should have survived the rotation")
        XCTAssertTrue(
            waitUntil { map.isHittable },
            "and should still be there to be panned, not covered by a sheet"
        )
        XCTAssertTrue(
            waitUntil { map.frame == app.frame },
            "and should have the whole window, as it does in portrait (map \(map.frame), app \(app.frame))"
        )

        // There is no `map-sheet` in landscape: the contents are in a panel,
        // and its width is the assertion.
        let panel = element("map-side-panel", in: app)
        XCTAssertTrue(
            panel.waitForExistence(timeout: UITestTimeout.navigation),
            "landscape should draw the sheet's contents as a side panel"
        )
        XCTAssertTrue(
            waitUntil { panel.frame.width < app.frame.width * Self.maximumSheetWidthShare },
            "the sheet's contents should sit beside the map, not over it"
        )
        XCTAssertTrue(
            element("map-search", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation),
            "and should still be usable — searching is what the sheet is for"
        )

        turn(app, to: .portrait)
        XCTAssertTrue(
            map.waitForExistence(timeout: UITestTimeout.navigation),
            "the map should survive the way back out of landscape"
        )
        XCTAssertTrue(
            sheet.waitForExistence(timeout: UITestTimeout.navigation),
            "the sheet should be presented again on the way back"
        )
        XCTAssertTrue(
            panel.waitForNonExistence(timeout: UITestTimeout.navigation),
            "and the panel should have gone with the landscape it belongs to"
        )
    }

    /// The panel hosts the same navigation stack the sheet does, so what was
    /// pushed is still pushed.
    @MainActor
    func testLandscapeKeepsThePushedHikeScreen() {
        let app = launchUpright(
            arguments: ["--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )
        openHikeDetail(in: app)

        turn(app, to: .landscapeLeft)

        XCTAssertTrue(
            app.navigationBars[UITestFixture.importedHikeTitle]
                .waitForExistence(timeout: UITestTimeout.navigation),
            "the hike's screen should still be the one on top"
        )
        XCTAssertTrue(
            element("trail-map", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation)
        )
    }

    @MainActor
    func testRotationKeepsTheSelectedHistorySegment() {
        let app = launchUpright(arguments: [
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-seed-walks=HalfLoop",
        ])
        openHikeDetail(in: app)
        let history = app.segmentedControls["walk-segment"].buttons["History"]
        history.tap()
        XCTAssertTrue(history.isSelected)
        for orientation in [UIDeviceOrientation.landscapeLeft, .landscapeRight, .portrait] {
            turn(app, to: orientation)
            XCTAssertTrue(waitForOneHost(of: "walk-segment", in: app))
            XCTAssertTrue(history.isSelected, "rotation must preserve the selected section")
        }
    }

    @MainActor
    func testRotationKeepsTheCurrentPhoto() {
        let app = launchUpright(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-seed-photos=3",
        ])
        openFirstPhoto(of: 3, in: app)
        swipeToPhoto(2, of: 3, in: app)
        for orientation in [UIDeviceOrientation.landscapeLeft, .landscapeRight, .portrait] {
            turn(app, to: orientation)
            XCTAssertTrue(app.navigationBars["2 of 3"].waitForExistence(timeout: UITestTimeout.navigation))
        }
        // The restored scroll position must also drive subsequent paging.
        swipeToPhoto(3, of: 3, in: app)
    }

    /// A photograph turned to landscape takes the window, and the hike is in
    /// the panel beside the map when the photograph is closed.
    @MainActor
    func testLandscapePhotoViewerFillsTheWindow() {
        let app = launchUpright(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-seed-photos=3",
        ])
        openFirstPhoto(of: 3, in: app)

        turn(app, to: .landscapeLeft)
        let gallery = photoGallery(in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.navigation) {
                gallery.frame.width > app.frame.width * Self.minimumFilledWindowShare
                    && gallery.frame.height > app.frame.height * Self.minimumFilledWindowShare
            },
            "the photograph should take the window, not the panel's column"
        )

        closePhotoGallery(in: app)
        let panel = element("map-side-panel", in: app)
        XCTAssertTrue(
            app.navigationBars[UITestFixture.importedHikeTitle]
                .waitForExistence(timeout: UITestTimeout.navigation)
        )
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.navigation) {
                panel.frame.width < app.frame.width * Self.maximumSheetWidthShare
            },
            "with the map in view beside the panel"
        )
    }

    /// The share form's gallery is full screen in landscape too.
    ///
    /// Opened in landscape and not turned into it: the form is presented from
    /// the hike's screen, and a turn moves that screen to another host, which
    /// takes the form down.
    @MainActor
    func testLandscapeShareGalleryFillsTheWindow() {
        let app = startUpright {
            launchCommunity(
                scenario: .seeded,
                extraArguments: [
                    "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                    "--ui-test-seed-photos=3",
                ]
            )
        }
        turn(app, to: .landscapeLeft)
        openHikeDetail(in: app)
        scrollToTap(element("community-share-button", in: app), in: app)
        // Dragged by coordinate, because ``scrollIntoView(_:in:attempts:)``
        // picks its container by height, and in landscape the side panel stands
        // under the form. Nor through a query for the form's list, which
        // matches on rows that scroll out of it.
        XCTAssertTrue(app.navigationBars["Share Hike"].waitForExistence(timeout: UITestTimeout.navigation))
        let viewPhotos = element("community-share-view-photos", in: app)
        for _ in 0..<Self.formSwipes where !isReachable(viewPhotos, in: app) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        }
        tapWhenReady(viewPhotos)
        XCTAssertTrue(app.navigationBars["1 of 3"].waitForExistence(timeout: UITestTimeout.navigation))

        let gallery = element("community-share-photo-viewer", in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.navigation) {
                gallery.frame.width > app.frame.width * Self.minimumFilledWindowShare
                    && gallery.frame.height > app.frame.height * Self.minimumFilledWindowShare
            },
            "the share form's gallery should take the window in landscape"
        )
    }

    @MainActor
    func testLandscapeWeatherClearsThePanel() {
        let app = launchUpright(arguments: ["--ui-test-weather"])
        let badge = element("weather-badge", in: app)
        XCTAssertTrue(badge.waitForExistence(timeout: UITestTimeout.navigation))
        for orientation in [UIDeviceOrientation.landscapeLeft, .landscapeRight] {
            turn(app, to: orientation)
            let panel = element("map-side-panel", in: app)
            XCTAssertTrue(panel.waitForExistence(timeout: UITestTimeout.navigation))
            XCTAssertTrue(
                waitUntil { badge.frame.minX >= panel.frame.maxX && badge.frame.maxX <= app.frame.maxX },
                "the badge should clear the panel and the edge (badge \(badge.frame), panel \(panel.frame))"
            )
            XCTAssertTrue(waitUntil { badge.isHittable })
        }
    }

    /// The weather badge sits under *Search this area*, upright and turned:
    /// side by side the two overlap. Held against the pill and not against a
    /// figure, because the numbers that place both are the app's.
    @MainActor
    func testWeatherSitsUnderSearchThisArea() {
        let app = startUpright { launchCommunity(scenario: .published, extraArguments: ["--ui-test-weather"]) }
        selectCommunityTab(in: app)
        let badge = element("weather-badge", in: app)
        let pill = element("community-search-this-area", in: app)
        XCTAssertTrue(badge.waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertTrue(pill.waitForExistence(timeout: UITestTimeout.navigation))

        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            turn(app, to: orientation)
            // Waited on: the tree can answer with the last orientation's frames
            // for a moment after the window turns.
            XCTAssertTrue(
                waitUntil(timeout: UITestTimeout.navigation) {
                    let gap = badge.frame.minY - pill.frame.maxY
                    return gap >= 0 && gap < Self.maximumBadgeGapUnderThePill
                },
                """
                \(orientation.isPortrait ? "upright" : "turned"), the badge should sit directly under \
                Search this area, not beside it (badge \(badge.frame), pill \(pill.frame))
                """
            )
        }
    }

    /// In landscape the credit line is at the foot of the map: there is no
    /// sheet for it to stand above, and ``SheetMetrics`` reports nothing there.
    @MainActor
    func testLandscapePutsTheCreditLineAtTheBottom() {
        let app = launchUpright()
        let credit = element("map-attribution", in: app)
        XCTAssertTrue(
            credit.waitForExistence(timeout: UITestTimeout.navigation),
            "the credit line should be up before the device is turned"
        )
        let panel = element("map-side-panel", in: app)

        turn(app, to: .landscapeLeft)
        XCTAssertTrue(panel.waitForExistence(timeout: UITestTimeout.navigation))

        XCTAssertTrue(
            waitUntil { credit.frame.maxY > app.frame.maxY - Self.maximumCreditLineLift },
            "nothing is under the credit line in landscape, so it belongs at the bottom"
        )
        XCTAssertTrue(
            waitUntil { credit.frame.minX >= panel.frame.maxX },
            "and beside the panel rather than behind it"
        )
    }
}

// MARK: - Shared with the gallery tests

// Shared with the class's other files, and out of its body because
// `test_case_accessibility` would have these private there.
extension OrientationUITests {
    /// The most of the window's width the panel may take. Half is generous:
    /// this catches a sheet that has taken the window.
    static let maximumSheetWidthShare: CGFloat = 0.5

    /// The least of the window a full-screen photograph's container may
    /// measure. Not all of it, because the container is laid out inside the
    /// safe area while the black behind the picture runs past it.
    static let minimumFilledWindowShare: CGFloat = 0.8

    // MARK: - Turning the device

    @MainActor
    func launchUpright(arguments: [String] = []) -> XCUIApplication {
        startUpright { launchApp(arguments: arguments) }
    }
}
