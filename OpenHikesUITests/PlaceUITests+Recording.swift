//
//  PlaceUITests+Recording.swift
//  OpenHikesUITests
//
//  *Add Place* while recording: a place of the hiker's own, whose spot the
//  sheet hands to the form a hike's screen adds places with, and what the sheet
//  says when OpenStreetMap could not be asked. See ``RecordingPlaceSheet``.
//

import XCTest

extension PlaceUITests {
    @MainActor
    func testRecordingAddsAnOwnPlaceThroughTheMapForm() {
        let app = launchWithLocation()
        startRecording(in: app)
        // Handed over again until it is taken: the location set before launch
        // is refused as older than the recording.
        walkRecordedTrace([UITestFixture.trailheadCoordinate], in: app)

        openRecordingPlaces(in: app)
        scrollToTap(app.buttons["recording-place-add-own"], in: app)

        XCTAssertTrue(
            element("hike-place-adder-title", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "your own place opens the map form"
        )
        XCTAssertTrue(element("hike-place-placeholder", in: app).exists, "with its pin on the map")
        XCTAssertFalse(element("recording-place-sheet", in: app).exists, "and the sheet out of the map's way")

        app.buttons["hike-place-adder-add"].tap()
        let title = element("hike-place-title", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: UITestTimeout.navigation), "adding opens the new place")
        XCTAssertEqual(title.label, "Viewpoint")
        popScreen(in: app)
        XCTAssertTrue(
            app.navigationBars["Record Hike"].waitForExistence(timeout: UITestTimeout.navigation),
            "back from the new place is the recording"
        )
    }

    @MainActor
    func testRecordingSaysWhyNoMappedPlaceIsOffered() {
        let app = launchWithLocation(arguments: ["--ui-test-trail-points=refused"])
        startRecording(in: app)
        walkRecordedTrace([UITestFixture.trailheadCoordinate], in: app)

        openRecordingPlaces(in: app)

        let refusal = app.staticTexts.matching(NSPredicate(format: "label == %@", "OpenStreetMap unavailable"))
        XCTAssertTrue(
            refusal.firstMatch.waitForExistence(timeout: UITestTimeout.navigation),
            "a refused search says so"
        )
        XCTAssertEqual(refusal.count, 1, "once, in the list and not under it as well")
        XCTAssertFalse(
            app.staticTexts["Nothing mapped right here."].exists,
            "and never that the spot has nothing, which nobody knows"
        )
    }
}
