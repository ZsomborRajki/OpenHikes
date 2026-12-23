//
//  PhotoUITests.swift
//  OpenHikesUITests
//
//  The photo pipeline, with what the Simulator cannot give it stood in for: it
//  has no camera, and the library picker is a system process a test may not
//  drive.
//
//  So the picker test asserts only that the real one came up and that leaving
//  it left the sheet standing, and the gallery tests seed images with
//  `--ui-test-seed-photos`, through the app's own importer.
//

import XCTest

nonisolated final class PhotoUITests: XCTestCase {
    /// The library picker hangs off the sheet's contents. The sheet is never
    /// taken down, so a `.photosPicker` attached beside it is silently never
    /// presented. Leaving the picker must not take the sheet with it either.
    @MainActor
    func testOpensAndClosesThePhotoLibraryPickerOverTheSheet() {
        let app = launchApp(
            arguments: ["--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )

        openHikeDetail(in: app)

        // A map control can be in the tree while the half-height sheet covers
        // it, and a tap on it then lands on the sheet.
        dragSheet(to: .compact, in: app)

        let library = element("map-photo-library-button", in: app)
        XCTAssertTrue(
            waitUntil {
                isReachable(library, in: app)
                    && library.frame.maxY < element("map-sheet", in: app).frame.minY
            },
            "the library button must be reachable above the sheet before it is tapped"
        )
        library.tap()

        // The picker is out of process. Its Cancel is there whatever the
        // library holds.
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(
            cancel.waitForExistence(timeout: UITestTimeout.existence),
            "tapping the library button should present the photo picker"
        )

        cancel.tap()
        XCTAssertTrue(
            cancel.waitForNonExistence(timeout: UITestTimeout.navigation),
            "cancelling must dismiss the photo picker"
        )
        XCTAssertTrue(
            element("map-sheet", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation),
            "dismissing the picker must leave the app's sheet standing"
        )
        XCTAssertTrue(
            app.navigationBars[UITestFixture.importedHikeTitle].exists,
            "and must not pop the screen the pill was offered from"
        )
    }

    /// The camera pill leaves the map with the hike's screen it belongs to, and
    /// comes back when the screen does: a picker opened from a pill left behind
    /// would have nothing to file a photograph into.
    @MainActor
    func testWithdrawsTheCameraPillWhenLeavingAHike() {
        let app = launchApp(
            arguments: ["--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )

        openHikeDetail(in: app)
        let camera = element("map-camera-button", in: app)
        XCTAssertTrue(
            camera.waitForExistence(timeout: UITestTimeout.navigation),
            "opening a hike should offer the pill"
        )

        popScreen(in: app)
        XCTAssertTrue(
            camera.waitForNonExistence(timeout: UITestTimeout.existence),
            "leaving the hike should take the pill with it"
        )
        XCTAssertFalse(
            element("map-photo-library-button", in: app).exists,
            "the library button goes with the camera one"
        )

        openHikeDetail(in: app)
        XCTAssertTrue(
            element("map-camera-button", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation),
            "and reopening the hike must offer the pill again"
        )
    }

    /// Deleting the last photograph closes a gallery with nothing left to show.
    @MainActor
    func testBrowsesSeededPhotosAndDeletesOne() {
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
        // By their place in the walk: their identifiers are photo UUIDs.
        photoTile(at: 1, of: 2, in: app).tap()

        let viewer = element("photo-viewer", in: app)
        XCTAssertTrue(
            viewer.waitForExistence(timeout: UITestTimeout.navigation),
            "tapping a tile should open the photo"
        )
        assertGalleryToolbarArrangement(in: app)

        // The trash button is an offer: photo pixels stay on the device the
        // photo was added on, so the deletion is behind a question.
        element("photo-delete-button", in: app).tap()
        confirmDestructive("Delete Photo", in: app, failureMessage: Self.shouldAsk)
        XCTAssertTrue(
            app.navigationBars["1 of 1"]
                .waitForExistence(timeout: UITestTimeout.navigation),
            "deleting one of two should leave the viewer on the other"
        )

        element("photo-delete-button", in: app).tap()
        confirmDestructive("Delete Photo", in: app, failureMessage: Self.shouldAsk)
        XCTAssertTrue(
            viewer.waitForNonExistence(timeout: UITestTimeout.existence),
            "deleting the last photo should close the viewer"
        )
        XCTAssertTrue(
            app.navigationBars[UITestFixture.importedHikeTitle]
                .waitForExistence(timeout: UITestTimeout.navigation),
            "a viewer with nothing left to view should return to the hike"
        )
    }

    /// *Show on Map* closes the gallery onto the hike it was opened from, with
    /// the sheet at its middle detent, the camera on where the photograph was
    /// taken and its pin open. The pin's preview opens the gallery at that
    /// photograph again, and *Back* returns to the map with the pin still open.
    ///
    /// One seeded photograph, so there is no question which one a tap on the
    /// pin meant.
    @MainActor
    func testOpensTheGalleryFromAPhotoPinOnTheMap() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-seed-photos=1",
            ]
        )

        openHikeDetail(in: app)
        XCTAssertTrue(
            scrollIntoView(element("hike-photo-strip", in: app), in: app)
        )
        photoTile(at: 1, of: 1, in: app).tap()

        XCTAssertTrue(
            photoGallery(in: app).waitForExistence(timeout: UITestTimeout.navigation)
        )
        let showOnMap = element("photo-show-on-map-button", in: app)
        XCTAssertTrue(
            showOnMap.exists,
            "a seeded photo is anchored to the route, so it has a place to show"
        )
        showOnMap.tap()

        awaitClosedPhotoGallery(in: app)
        XCTAssertTrue(
            app.navigationBars[UITestFixture.importedHikeTitle].exists,
            "the hike the photo was opened from should be there again"
        )
        // The camera frames against the middle detent, so the sheet has to be
        // there: see `MapCoordinator+RouteFitting.swift`.
        expectSheet(at: .middle, in: app, "showing a photo on the map should rest the sheet at its middle detent")

        // MapKit's own callout, opened by *Show on Map* and not by a tap on the
        // marker.
        let preview = element("photo-pin-preview", in: app)
        XCTAssertTrue(
            preview.waitForExistence(timeout: UITestTimeout.navigation),
            "the photograph's pin should be open, not a marker to find"
        )
        XCTAssertLessThan(
            preview.frame.maxY,
            element("map-sheet", in: app).frame.minY,
            "and the map should have framed it into the part the sheet is not over"
        )
        preview.tap()

        XCTAssertTrue(
            app.navigationBars["1 of 1"].waitForExistence(timeout: UITestTimeout.navigation),
            "the viewer should open at the photo whose pin was tapped"
        )

        closePhotoGallery(in: app)
        XCTAssertTrue(preview.exists, "and Back should come back to that pin, still open")
        expectSheet(at: .middle, in: app, "with the sheet where it was")
    }

    /// Finding a hike's photographs in the library, from a hike with none to
    /// tiles in the strip. Only the library is stood in for; the matching and
    /// the import are the app's.
    ///
    /// Opened again at the end, because a photograph already imported must not
    /// be offered a second time.
    @MainActor
    func testMatchesLibraryPhotosToAHikeAndImportsThem() {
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
        discover.tap()

        let grid = element("photo-discovery-grid", in: app)
        XCTAssertTrue(
            grid.waitForExistence(timeout: UITestTimeout.existence),
            "photos taken during the walk should be offered for review"
        )
        XCTAssertTrue(
            element("discovered-photo-0", in: app).exists,
            "and each of them should be a reviewable tile"
        )

        element("photo-discovery-add-button", in: app).tap()

        let strip = element("hike-photo-strip", in: app)
        XCTAssertTrue(
            strip.waitForExistence(timeout: UITestTimeout.existence),
            "adding the matches should close the sheet and file them into the "
                + "hike's gallery"
        )
        XCTAssertTrue(
            photoTile(at: 1, of: 3, in: app).waitForExistence(
                timeout: UITestTimeout.navigation
            ),
            "and each one should be placed at its own point on the walk"
        )

        let again = element("photo-discovery-button", in: app)
        XCTAssertTrue(
            scrollIntoView(again, in: app),
            "the offer should still stand for photos taken later"
        )
        again.tap()
        XCTAssertTrue(
            element("photo-discovery-empty", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "a second look should find nothing: they are already imported"
        )
        element("photo-discovery-done-button", in: app).tap()
        XCTAssertTrue(
            app.navigationBars[UITestFixture.importedHikeTitle]
                .waitForExistence(timeout: UITestTimeout.navigation),
            "and dismissing it should leave the hike standing"
        )
    }

    /// A library with nothing taken during this walk says so: a blank sheet
    /// would read as a hang.
    @MainActor
    func testExplainsWhenNoLibraryPhotosMatchTheHike() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-photo-library=0",
            ]
        )

        openHikeDetail(in: app)

        let discover = element("photo-discovery-button", in: app)
        XCTAssertTrue(
            scrollIntoView(discover, in: app),
            "the offer stands whether or not the library has anything in it"
        )
        discover.tap()

        XCTAssertTrue(
            element("photo-discovery-empty", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "an empty library should be explained rather than left blank"
        )
        XCTAssertFalse(
            element("photo-discovery-add-button", in: app).exists,
            "and nothing should be offered to add"
        )
    }

    private static let shouldAsk = "deleting a photograph should ask first"
}

// The map's half of the photographs.
extension PhotoUITests {
    /// The pins belong to the hike's screen and not to the strip on its
    /// Details: reading its History leaves them on the map, and deleting the
    /// last photograph still takes its pin away.
    @MainActor
    func testPhotoPinsOutliveHistoryAndLeaveWithTheirPhoto() {
        let app = launchApp(
            arguments: [
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-seed-photos=1",
            ]
        )
        openHikeDetail(in: app)
        let pin = element("photo-pin", in: app)
        XCTAssertTrue(pin.waitForExistence(timeout: UITestTimeout.navigation), "a hike's photo stands on the map")

        app.segmentedControls["walk-segment"].buttons["History"].tap()
        XCTAssertTrue(element("walk-history-empty", in: app).waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertTrue(pin.exists, "reading the hike's history keeps its photos on the map")

        app.segmentedControls["walk-segment"].buttons["Details"].tap()
        XCTAssertTrue(scrollIntoView(element("hike-photo-strip", in: app), in: app))
        photoTile(at: 1, of: 1, in: app).tap()
        element("photo-delete-button", in: app).tap()
        confirmDestructive("Delete Photo", in: app, failureMessage: Self.shouldAsk)
        XCTAssertTrue(
            app.navigationBars[UITestFixture.importedHikeTitle].waitForExistence(timeout: UITestTimeout.navigation)
        )
        XCTAssertTrue(pin.waitForNonExistence(timeout: UITestTimeout.existence), "a deleted photo's pin leaves the map")
    }
}
