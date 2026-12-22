//
//  PlaceUITests+Nearby.swift
//  OpenHikesUITests
//
//  *Places Nearby*: what OpenStreetMap has around a walk being recorded,
//  asked about as the screen opens, and added to the recording one at a time.
//
//  Against ``SeededTrailPointSource``, which answers the same four places
//  whatever area is asked — so this is about the screen, not the geometry
//  ``PlacesNearbyFrame`` decides, which `PlacesNearbyTests` covers.
//

import XCTest

extension PlaceUITests {
    private static let nearbyHut = "Lakeshore Hut"

    @MainActor
    func testPlacesNearbyAddsAPlaceToTheRecording() {
        let app = makeApp(
            arguments: [
                "--ui-test-enable-location",
                "--ui-test-trail-points=seeded",
            ]
        )
        app.resetAuthorizationStatus(for: .location)
        addLocationPermissionMonitor()
        setSimulatedLocation(UITestFixture.trailheadCoordinate)
        defer { XCUIDevice.shared.location = nil }

        launch(app)
        startRecording(in: app)
        // Handed over again until it is taken: the location set before launch
        // is older than the recording, and is refused as such.
        let points = element("recording-point-count", in: app)
        XCTAssertTrue(
            points.waitForExistence(timeout: UITestTimeout.existence),
            "the walk needs a fix for the screen to frame"
        )
        walkRecordedTrace([UITestFixture.trailheadCoordinate], countedBy: points)

        openRecordingPlacesNearby(in: app)
        XCTAssertTrue(
            element("places-nearby-list", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "opening asks about the area around the walk, with no tap on the map"
        )
        XCTAssertFalse(app.segmentedControls["places-around-reach"].exists, "and there is no Within to choose")

        switchOffEveryPlaceKind(in: app)
        XCTAssertFalse(app.buttons["Add \(Self.nearbyHut)"].exists, "with every kind off nothing is offered")
        element(PlaceKindFixture.shelter, in: app).tap()
        XCTAssertTrue(
            element(PlaceKindFixture.prompt, in: app).waitForNonExistence(timeout: UITestTimeout.existence),
            "and a kind is asked for only until one is on"
        )

        let add = app.buttons["Add \(Self.nearbyHut)"]
        scrollToTap(add, in: app)
        XCTAssertTrue(add.waitForNonExistence(timeout: UITestTimeout.existence), "adding is immediate")

        popScreen(in: app)
        XCTAssertTrue(app.navigationBars["Record Hike"].waitForExistence(timeout: UITestTimeout.navigation))
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", Self.nearbyHut)).firstMatch
        scrollIntoView(row, in: app)
        XCTAssertTrue(row.exists, "the recording keeps the place")
    }
}
