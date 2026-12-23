//
//  TrailMakerUITests.swift
//  OpenHikesUITests
//
//  Drawing a trail, from the pill on the map to a row in the library.
//
//  Whether pressing the map puts a point down has no unit test and cannot have
//  one: the touch system sets the recognizer's state and location. Nor can one
//  say whether the place sheet a press opens is within reach over the map
//  sheet. Here the buttons are pressed; what each does to the draft is the unit
//  suites'.
//

import XCTest

nonisolated final class TrailMakerUITests: XCTestCase {
    /// What the drawn trail is named.
    private static let trailName = "Saturday Ridge"

    /// The whole feature end to end: open the maker from the map, put three
    /// points down, save, and find the trail in the library.
    @MainActor
    func testDrawingATrailSavesItToTheLibrary() {
        let (app, map) = launchTrailMaker()

        // Nothing is down yet: two empty fields, and a sentence saying what to
        // do about them.
        XCTAssertTrue(
            element("trail-draft-open-start", in: app).exists
                && element("trail-draft-open-destination", in: app).exists,
            "an empty maker should open with a start and a destination to fill"
        )
        XCTAssertFalse(
            element("trail-draft-point-1", in: app).exists,
            "and neither field is filled in for the hiker"
        )
        XCTAssertTrue(
            element("trail-draft-empty", in: app).exists,
            "an empty maker should say how to start"
        )
        let save = element("trail-draft-save", in: app)
        XCTAssertFalse(
            save.isEnabled,
            "a trail with no points cannot be saved"
        )

        drawTrailPoints(Self.trailSpots, on: map, in: app)

        XCTAssertTrue(
            element("trail-draft-point-3", in: app).exists,
            "the third point should be listed"
        )
        XCTAssertTrue(
            element("trail-draft-length", in: app).exists,
            "the maker should show how long the line is so far"
        )
        XCTAssertTrue(save.isEnabled, "three points is a trail")

        save.tap()
        nameTheTrail(Self.trailName, in: app)

        XCTAssertTrue(
            app.navigationBars[Self.trailName].waitForExistence(
                timeout: UITestTimeout.navigation
            ),
            "saving should open the trail it just made"
        )

        popScreen(in: app)
        awaitHikeRow(titled: Self.trailName, in: app)
    }

    /// The ✕ asks what becomes of the drawing, and *Discard Trail* throws it
    /// away.
    @MainActor
    func testClosingCanDiscardTheDrawing() {
        let (app, map) = launchTrailMaker()
        drawTrailPoints(Array(Self.trailSpots.prefix(2)), on: map, in: app)

        closeTrailMaker(choosing: "Discard Trail", in: app)

        openTrailMaker(in: app)
        XCTAssertTrue(
            element("trail-draft-empty", in: app).waitForExistence(
                timeout: UITestTimeout.navigation
            ),
            "a discarded drawing should not come back"
        )
    }

    /// Back keeps the drawing without asking, and the next visit picks it up.
    @MainActor
    func testBackKeepsTheDrawingForLaterWithoutConfirmation() {
        let (app, map) = launchTrailMaker()
        drawTrailPoints(Array(Self.trailSpots.prefix(2)), on: map, in: app)
        popScreen(in: app)
        XCTAssertFalse(
            app.buttons["Discard Trail"].exists,
            "back should keep the drawing without opening the close dialog"
        )
        XCTAssertTrue(
            waitUntil { element("map-sheet", in: app).exists },
            "back should return immediately to the map"
        )

        openTrailMaker(in: app)
        XCTAssertTrue(
            element("trail-draft-point-2", in: app).waitForExistence(
                timeout: UITestTimeout.navigation
            ),
            "a drawing kept for later should be there the next time"
        )
    }

    /// The maker's pill and the camera's share one slot: the search screen has
    /// the first and a hike's screen the second, never both.
    @MainActor
    func testTheMakerAndCameraPillsTakeTurns() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )
        let maker = element("map-trail-maker-button", in: app)
        let camera = element("map-camera-button", in: app)

        XCTAssertTrue(
            maker.waitForExistence(timeout: UITestTimeout.existence),
            "the search screen offers the maker"
        )
        XCTAssertFalse(camera.exists, "and not the camera, which has nothing to file into")

        openHikeDetail(in: app)
        XCTAssertTrue(
            camera.waitForExistence(timeout: UITestTimeout.existence),
            "a pushed hike offers the camera"
        )
        // Waited for: the pill leaves on a fade, and is in the hierarchy until
        // it is over.
        XCTAssertTrue(
            waitUntil { !maker.exists },
            "the maker should give up the slot it shares with the camera"
        )

        popScreen(in: app)
        XCTAssertTrue(
            waitUntil { maker.exists && !camera.exists },
            "backing out should hand the slot back"
        )
    }

    /// The switch that makes legs follow mapped paths is offered only when
    /// there is a graph to ask.
    ///
    /// So its presence shows that the trail graph reached the maker at all
    /// (`OpenHikesModel+Composition.swift`): the maker builds and draws
    /// perfectly well without one, and no unit test sees the difference.
    @MainActor
    func testTheSwitchIsOfferedOnlyWhenThereIsAGraphToAsk() {
        let withoutGraph = launchApp()
        openTrailMaker(in: withoutGraph)
        XCTAssertFalse(
            element("trail-draft-snap", in: withoutGraph).exists,
            "a launch that cannot ask OpenStreetMap should not offer to"
        )
        withoutGraph.terminate()

        let app = launchApp(
            arguments: ["--ui-test-trail-graph=\(UITestFixture.trailGraphName)"]
        )
        openTrailMaker(in: app)
        XCTAssertTrue(
            element("trail-draft-snap", in: app).waitForExistence(
                timeout: UITestTimeout.navigation
            ),
            "a launch with a trail graph should offer to follow paths"
        )
    }

    /// Turning it off keeps the points.
    @MainActor
    func testTurningPathFollowingOffKeepsTheDrawing() {
        let (app, map) = launchTrailMaker(
            arguments: ["--ui-test-trail-graph=\(UITestFixture.trailGraphName)"]
        )
        drawTrailPoints(Self.trailSpots, on: map, in: app)

        let snap = element("trail-draft-snap", in: app)
        XCTAssertTrue(
            scrollIntoView(snap, in: app),
            "the Follow Paths switch should remain reachable below the stops"
        )
        snap.tap()

        XCTAssertTrue(
            element("trail-draft-point-3", in: app).exists,
            "straightening the line should not take the points away"
        )
        XCTAssertTrue(
            element("trail-draft-save", in: app).isEnabled,
            "a straightened trail is still a trail"
        )
    }

    // MARK: - Helpers

    /// Presses the ✕ and answers the question it asks about the drawing.
    @MainActor
    private func closeTrailMaker(choosing answer: String, in app: XCUIApplication) {
        element("trail-draft-close", in: app).tap()
        let button = app.buttons[answer]
        XCTAssertTrue(
            button.waitForExistence(timeout: UITestTimeout.navigation),
            "closing a drawing should ask what becomes of it"
        )
        button.tap()
        XCTAssertTrue(
            waitUntil { element("map-sheet", in: app).exists },
            "\(answer) should land back on the map"
        )
    }

}

// MARK: - Editing what is already drawn

/// A swipe action, a direct drag and a press that lands on a line are gestures
/// only a simulator makes.
extension TrailMakerUITests {
    /// Through the trailing swipe action: the list rests outside edit mode, so
    /// no delete circle occupies the leading edge.
    @MainActor
    func testRemovingAStop() {
        let (app, map) = launchTrailMaker()
        drawTrailPoints(Self.trailSpots, on: map, in: app)

        let third = element("trail-draft-point-3", in: app)
        XCTAssertFalse(app.buttons["Delete"].exists, "no leading delete control should be visible")
        element("trail-draft-point-2", in: app).swipeLeft()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(
            delete.waitForExistence(timeout: UITestTimeout.existence),
            "swiping a stop should reveal the standard delete action"
        )
        delete.tap()
        XCTAssertTrue(
            waitUntil { !third.exists },
            "deleting should leave two points"
        )
        XCTAssertTrue(
            element("trail-draft-point-2", in: app).label.contains("Destination"),
            "the stop after the deleted one should close the gap"
        )
    }

    /// *Add Stop* on a pin dropped on a leg puts the point into it, not onto
    /// the end.
    @MainActor
    func testPressingALegAddsAPointInTheMiddle() {
        let (app, map) = launchTrailMaker()
        let ends = Array(Self.trailSpots.prefix(2))
        drawTrailPoints(ends, on: map, in: app)
        let length = element("trail-draft-length", in: app).label

        // A third of the way along the straight leg between the two presses:
        // halfway is where the route's time bubble sits, which would take the
        // press.
        let onTheLeg = CGVector(
            dx: ends[0].dx + (ends[1].dx - ends[0].dx) / 3,
            dy: ends[0].dy + (ends[1].dy - ends[0].dy) / 3
        )
        dropPin(at: onTheLeg, on: map)
        tapInPlaceSheet("trail-place-add-stop", in: app)

        let third = element("trail-draft-point-3", in: app)
        XCTAssertTrue(
            third.waitForExistence(timeout: UITestTimeout.navigation),
            "Add Stop should put a third point down"
        )
        // It went in at row two: an append would leave row two at the trail's
        // old length, and an insert moves it short of it. The distance under a
        // row's heading is hidden from VoiceOver, so it is read from the row's
        // value.
        XCTAssertFalse(
            (element("trail-draft-point-2", in: app).value as? String ?? "").contains(length),
            "a point appended to the end would have left row two at \(length)"
        )
        XCTAssertTrue(
            (third.value as? String ?? "").contains(element("trail-draft-length", in: app).label),
            "the last row should sit at the trail's full length"
        )
    }

    /// Reordering directly, with no Edit mode to enter first. The drag is slow
    /// and held, because a reorder commits on the drop.
    @MainActor
    func testReorderingThePoints() {
        let (app, map) = launchTrailMaker()
        drawTrailPoints(Self.trailSpots, on: map, in: app)
        let length = element("trail-draft-length", in: app).label

        let first = element("trail-draft-point-1", in: app)
        XCTAssertFalse(app.navigationBars.buttons["Edit"].exists)

        // A press and hold anywhere on the row lifts it. The destination goes
        // to the top, because a one-place move is the drop iOS 27.0's
        // `reorderable()` sometimes misplaces: see `TrailStopReordering.swift`.
        //
        // The same three places in another order are a different length.
        XCTAssertTrue(
            dragRouteRow(
                element("trail-draft-point-3", in: app),
                to: first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
            ) { element("trail-draft-length", in: app).label != length },
            "reordering the points should change the trail they describe"
        )

        XCTAssertTrue(
            element("trail-draft-close", in: app).exists,
            "the ✕ stays put while rows are being dragged"
        )
        // Save is the system's confirm button, which is itself called Done: any
        // other Done up there would be an editing mode's.
        XCTAssertEqual(
            app.navigationBars.buttons
                .matching(NSPredicate(format: "label == 'Done' AND identifier != 'trail-draft-save'"))
                .count,
            0,
            "no editing mode should have put a Done of its own in the bar"
        )
        XCTAssertTrue(
            element("trail-draft-save", in: app).isEnabled,
            "a reordered trail is still a trail"
        )
    }
}

// MARK: - The route list, and the search behind it

/// The route list: each row is a field that opens a search, with *Add Stop*
/// under them. Only a simulator shows that a place picked in the sheet lands in
/// the row the sheet was opened from.
extension TrailMakerUITests {
    /// The two empty fields each open the search, and *Add Stop* waits until
    /// both are filled.
    @MainActor
    func testTheOpenFieldsOpenTheSearch() {
        let (app, map) = launchTrailMaker()
        XCTAssertFalse(
            element("trail-draft-add-stop", in: app).exists,
            "the open fields are the way in, and Add Stop would be a second answer to one question"
        )

        element("trail-draft-open-destination", in: app).tap()
        XCTAssertTrue(
            element("trail-stop-search-field", in: app).waitForExistence(
                timeout: UITestTimeout.navigation
            ),
            "an open field should open the search sheet"
        )
        XCTAssertTrue(
            app.navigationBars["Destination"].exists,
            "the sheet should say which field it was opened from"
        )
        // This launch has no fix and no recents: the row waits for a position
        // rather than being missing until one comes.
        XCTAssertTrue(
            element("trail-stop-search-here", in: app).exists,
            "My Location should head the list before anything is typed"
        )
        element("trail-stop-search-cancel", in: app).tap()
        XCTAssertTrue(
            waitUntil { !element("trail-stop-search-field", in: app).exists },
            "cancelling should put the search away"
        )

        drawTrailPoints(Array(Self.trailSpots.prefix(2)), on: map, in: app)
        let add = element("trail-draft-add-stop", in: app)
        XCTAssertTrue(
            add.waitForExistence(timeout: UITestTimeout.navigation),
            "a route with both ends should offer to add a stop"
        )
        add.tap()
        XCTAssertTrue(
            element("trail-stop-search-field", in: app).waitForExistence(
                timeout: UITestTimeout.navigation
            ),
            "Add Stop should open the search sheet"
        )
        element("trail-stop-search-cancel", in: app).tap()
    }

    /// A stop is still a tappable search field while it carries the drag and
    /// the swipe.
    @MainActor
    func testTappingAStopOpensTheSearchOnThatRow() {
        let (app, map) = launchTrailMaker()
        drawTrailPoints(Self.trailSpots, on: map, in: app)

        // The middle of three, whose role is neither of the two ends', so the
        // sheet says which row it opened on.
        element("trail-draft-point-2", in: app).tap()

        XCTAssertTrue(
            element("trail-stop-search-field", in: app).waitForExistence(
                timeout: UITestTimeout.navigation
            ),
            "a stop row should open the search alongside its editing gestures"
        )
        XCTAssertTrue(
            app.navigationBars["Stop 2"].exists,
            "the sheet should say which row it was opened from"
        )
        element("trail-stop-search-cancel", in: app).tap()

        XCTAssertTrue(
            waitUntil { element("trail-draft-point-3", in: app).exists },
            "cancelling the search should leave the route as it was"
        )
    }

    /// Every row says what it is to the route. Under automation nothing
    /// reverse-geocodes, so these are the names a stop has without a place's:
    /// `makeTrailStopNaming()` is `nil` when tests are running.
    @MainActor
    func testTheRouteReadsAsStartStopsAndDestination() {
        let (app, map) = launchTrailMaker()
        drawTrailPoints(Self.trailSpots, on: map, in: app)

        XCTAssertTrue(
            element("trail-draft-point-1", in: app).label.contains("Start"),
            "the first row is where the route starts"
        )
        XCTAssertTrue(
            element("trail-draft-point-2", in: app).label.contains("Stop 2"),
            "the middle row is a stop, called by its pin's number"
        )
        XCTAssertTrue(
            element("trail-draft-point-3", in: app).label.contains("Destination"),
            "the last row is where the route ends"
        )
    }
}

// MARK: - The place sheet

/// What a press on the map opens, over the map's own sheet: the place card, and
/// the one way a point goes down from the map.
extension TrailMakerUITests {
    /// Closing a dropped pin's card leaves the pin standing, and a tap on the
    /// pin opens the card again. *Remove Pin* is what takes it away, and it
    /// puts nothing on the trail.
    @MainActor
    func testTheDroppedPinStaysUntilItIsRemoved() {
        let (app, map) = launchTrailMaker()
        dropPin(at: Self.trailSpots[0], on: map)

        let sheet = element("trail-place-sheet", in: app)
        XCTAssertTrue(
            sheet.waitForExistence(timeout: UITestTimeout.navigation),
            "a press on the map should open the place sheet"
        )
        XCTAssertEqual(element("trail-place-title", in: app).label, "Dropped Pin")
        XCTAssertTrue(
            element("trail-place-coordinates", in: app).exists,
            "the sheet should say where the pin is"
        )
        XCTAssertTrue(element("trail-place-share", in: app).exists, "and offer to share it")

        tapInPlaceSheet("trail-place-close", in: app)
        let pin = element("trail-draft-dropped-pin", in: app)
        XCTAssertTrue(
            pin.waitForExistence(timeout: UITestTimeout.navigation),
            "closing the card should leave the pin on the map"
        )
        pin.tap()
        XCTAssertTrue(
            sheet.waitForExistence(timeout: UITestTimeout.navigation),
            "a tap on the pin should open its card again"
        )

        tapInPlaceSheet("trail-place-remove", in: app)

        XCTAssertTrue(
            waitUntil { !pin.exists },
            "Remove Pin should take the pin off the map"
        )
        XCTAssertFalse(
            element("trail-draft-point-1", in: app).exists,
            "removing the pin should put nothing on the trail"
        )
        XCTAssertTrue(
            element("trail-draft-open-start", in: app).exists,
            "and the start field should still be open"
        )
    }
}
