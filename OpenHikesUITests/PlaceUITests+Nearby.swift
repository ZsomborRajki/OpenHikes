//
//  PlaceUITests+Nearby.swift
//  OpenHikesUITests
//
//  *Places Nearby*: what OpenStreetMap has around a walk being recorded.
//
//  Against ``SeededTrailPointSource``, which answers the same four places
//  whatever area is asked, so this is about the screen and not the geometry.
//

import XCTest

extension PlaceUITests {
    private static let nearbyHut = "Lakeshore Hut"

    @MainActor
    func testPlacesNearbyAddsAPlaceToTheRecording() {
        let app = launchWithLocation(arguments: ["--ui-test-trail-points=seeded"])
        startRecording(in: app)
        // Handed over again until it is taken: the location set before launch
        // is refused as older than the recording.
        walkRecordedTrace([UITestFixture.trailheadCoordinate], in: app)

        openRecordingPlacesNearby(in: app)
        XCTAssertTrue(
            element("places-nearby-list", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "opening asks about the area around the walk, with no tap on the map"
        )
        XCTAssertFalse(app.segmentedControls["places-around-reach"].exists, "and there is no Within to choose")
        let offered = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", Self.nearbyHut)).firstMatch
        XCTAssertNotNil(offered.label.rangeOfCharacter(from: .decimalDigits), "each row says how far off its place is")

        switchOffEveryPlaceKind(in: app)
        XCTAssertFalse(app.buttons["Add \(Self.nearbyHut)"].exists, "with every kind off nothing is offered")
        element(PlaceKindFixture.camp, in: app).tap()
        XCTAssertTrue(
            element(PlaceKindFixture.prompt, in: app).waitForNonExistence(timeout: UITestTimeout.existence),
            "and a kind is asked for only until one is on"
        )
        XCTAssertTrue(
            app.staticTexts["Nothing Mapped"].waitForExistence(timeout: UITestTimeout.existence),
            "a kind the area has none of says so"
        )
        element(PlaceKindFixture.shelter, in: app).tap()

        let add = app.buttons["Add \(Self.nearbyHut)"]
        scrollToTap(add, in: app)
        XCTAssertTrue(add.waitForNonExistence(timeout: UITestTimeout.existence), "adding is immediate")

        popScreen(in: app)
        XCTAssertTrue(app.navigationBars["Record Hike"].waitForExistence(timeout: UITestTimeout.navigation))
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", Self.nearbyHut)).firstMatch
        scrollIntoView(row, in: app)
        XCTAssertTrue(row.exists, "the recording keeps the place")
    }

    /// The location set before launch is refused as older than the recording,
    /// so the screen opens with nowhere to look around yet.
    @MainActor
    func testPlacesNearbyLooksAroundOnceTheWalkHasAFix() {
        let app = launchWithLocation(arguments: ["--ui-test-trail-points=seeded"])
        startRecording(in: app)
        openRecordingPlacesNearby(in: app)
        XCTAssertTrue(
            app.staticTexts["No Location Yet"].waitForExistence(timeout: UITestTimeout.navigation),
            "the screen says why it lists nothing"
        )

        let list = element("places-nearby-list", in: app)
        let isFound = waitUntil(timeout: UITestTimeout.trace) {
            setSimulatedLocation(UITestFixture.trailheadCoordinate)
            return list.waitForExistence(timeout: UITestFixture.paceSeconds)
        }

        XCTAssertTrue(isFound, "the first fix is looked around with no tap")
    }

    /// The reason stays with the search, so nothing that takes the caption off
    /// the map takes it or *Try Again* off the sheet.
    @MainActor
    func testPlacesNearbyKeepsSayingItCouldNotSearch() {
        let app = startUpright { launchWithLocation(arguments: ["--ui-test-trail-points=refused"]) }
        startRecording(in: app)
        walkRecordedTrace([UITestFixture.trailheadCoordinate], in: app)
        openRecordingPlacesNearby(in: app)
        let retry = app.buttons["Try Again"]
        XCTAssertTrue(retry.waitForExistence(timeout: UITestTimeout.navigation), "a refused search offers to ask again")

        let close = element("places-around-search-notice-dismiss", in: app)
        tapWhenReady(close)
        XCTAssertTrue(close.waitForNonExistence(timeout: UITestTimeout.existence), "the caption closes")
        XCTAssertTrue(retry.exists, "and closes alone")

        dropPin(at: Self.pressSpot, on: element("trail-map", in: app))
        tapWhenReady(app.buttons["hike-place-adder-cancel"])
        XCTAssertTrue(retry.waitForExistence(timeout: UITestTimeout.navigation), "Add Place and back keeps it")

        let retries = app.buttons.matching(identifier: "Try Again")
        let panel = element("map-side-panel", in: app)
        turn(app, to: .landscapeLeft)
        XCTAssertTrue(panel.waitForExistence(timeout: UITestTimeout.navigation))
        // The panel's own, and not the one in the sheet, which leaves later.
        XCTAssertTrue(
            waitUntil { retries.count == 1 && retries.firstMatch.frame.maxX <= panel.frame.maxX },
            "a turn keeps it"
        )
        turn(app, to: .portrait)
        XCTAssertTrue(panel.waitForNonExistence(timeout: UITestTimeout.navigation))
        XCTAssertTrue(retry.waitForExistence(timeout: UITestTimeout.navigation), "and so does the turn back")
    }
}
