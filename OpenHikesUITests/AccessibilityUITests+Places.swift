//
//  AccessibilityUITests+Places.swift
//  OpenHikesUITests
//
//  The screens a saved hike's places open: forms with a kind picker, a note and
//  a photo strip, and lists whose every row carries its own add button.
//
//  Two of them need OpenStreetMap to answer, which `--ui-test-trail-points=`
//  stands in for: see ``SeededTrailPointSource``.
//

import XCTest

extension AccessibilityUITests {
    /// A place's own screen, once for each kind of place a hike holds: the
    /// hiker's own has a note and an *Edit* button, and OpenStreetMap's has
    /// neither but links to where it is corrected.
    @MainActor
    func testHikePlaceScreenPassesAccessibilityAudit() throws {
        let app = launchApp(arguments: ["--ui-test-import-gpx=\(PlaceFixture.gpxName)"])
        openHikeDetail(in: app, titled: PlaceFixture.hikeTitle)

        openPlace(named: PlaceFixture.ownPlace, in: app)
        XCTAssertTrue(
            element("hike-place-camera", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the audit is worth nothing against a screen that has not drawn yet"
        )
        try audit(app)

        popScreen(in: app)
        openPlace(named: PlaceFixture.mappedPlace, in: app)
        XCTAssertTrue(element("hike-place-camera", in: app).waitForExistence(timeout: UITestTimeout.existence))
        try audit(app)
    }

    /// Editing the hiker's own place: a name, a kind picker and a note.
    @MainActor
    func testHikePlaceEditorPassesAccessibilityAudit() throws {
        let app = launchApp(arguments: ["--ui-test-import-gpx=\(PlaceFixture.gpxName)"])
        openHikeDetail(in: app, titled: PlaceFixture.hikeTitle)
        openPlace(named: PlaceFixture.ownPlace, in: app)

        tapWhenReady(app.buttons["hike-place-edit"])
        XCTAssertTrue(
            element("hike-place-note-field", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the editor should have drawn before it is swept"
        )

        try audit(app)
    }

    /// *Add Place* from the map's pill, with the pin fixed in the middle of the
    /// map behind it. Swept as it opens and again after the map has moved under
    /// the pin.
    ///
    /// Without staged photographs, which automation cannot add here: the
    /// Simulator has no camera and the library picker is a system process.
    @MainActor
    func testHikePlaceAdderPassesAccessibilityAudit() throws {
        let app = launchApp(arguments: ["--ui-test-import-gpx=\(PlaceFixture.gpxName)"])
        openPlaceAdder(in: app)
        XCTAssertTrue(
            element("hike-place-adder-library", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the form should have drawn before it is swept"
        )
        let pin = element("hike-place-placeholder", in: app)
        XCTAssertTrue(pin.exists, "the new place's pin stands in the middle of the map")
        try audit(app)

        let coordinates = element("trail-place-coordinates", in: app)
        let opened = reading(of: coordinates)
        panPlaceMap(in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) { reading(of: coordinates) != opened },
            "the form's coordinates follow the map"
        )
        XCTAssertTrue(pin.exists, "the pin stays up while the map moves")
        try audit(app)
    }

    /// *Places Around Trail*, answered: the kind chips, *Within*, a list whose
    /// rows each carry an add button, and the pins on the map. Then the card a
    /// found place opens, before and after it is added.
    @MainActor
    func testPlacesAroundPassesAccessibilityAudit() throws {
        let app = launchPlacesAround()
        XCTAssertTrue(
            element("places-around-nearby", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the search should have answered before it is swept"
        )
        let add = app.buttons["Add Lakeshore Hut"]
        XCTAssertTrue(add.exists, "a found place's add button says which place it adds")
        XCTAssertTrue(
            app.buttons["trail-place-kind-Summit"].isSelected,
            "a kind switched on is a selected chip, and the fill is decoration — the trait is what says so"
        )

        try audit(app)

        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Thumsee Kopf")).firstMatch
        scrollToTap(row, in: app)
        let cardAdd = element("places-around-card-add", in: app)
        XCTAssertTrue(cardAdd.waitForExistence(timeout: UITestTimeout.navigation), "a found place's row opens its card")
        try audit(app)

        // Added, the same card has the place's camera, its library and its
        // photo strip.
        cardAdd.tap()
        XCTAssertTrue(element("places-around-card-camera", in: app).waitForExistence(timeout: UITestTimeout.existence))
        try audit(app)
    }

    /// *Places Around Trail*, refused: the copy a hiker reads when
    /// OpenStreetMap cannot be reached.
    @MainActor
    func testRefusedPlacesAroundPassesAccessibilityAudit() throws {
        let app = launchPlacesAround(arguments: PlaceFixture.refusedAroundArguments)
        XCTAssertTrue(
            app.buttons["Try Again"].waitForExistence(timeout: UITestTimeout.navigation),
            "a refused search should say so and offer to ask again"
        )

        try audit(app)
    }

    /// *Add Place* while recording: what OpenStreetMap has where the hiker
    /// stands, then a place of their own.
    @MainActor
    func testRecordingPlaceSheetPassesAccessibilityAudit() throws {
        let app = launchWithLocation(arguments: ["--ui-test-expanded-sheet", "--ui-test-trail-points=seeded"])
        startRecording(in: app)
        // *Add Place* before the first accepted fix is an alert and not the
        // sheet. The fix is handed over again until it is taken, because the
        // location set before launch is refused as older than the recording.
        walkRecordedTrace([UITestFixture.trailheadCoordinate], in: app)

        openRecordingPlaces(in: app)
        XCTAssertTrue(
            element("recording-place-suggestion", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "what is mapped at the trailhead should be offered before it is swept"
        )

        try audit(app)
    }
}
