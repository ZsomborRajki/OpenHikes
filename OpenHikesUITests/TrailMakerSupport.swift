//
//  TrailMakerSupport.swift
//  OpenHikesUITests
//
//  Opening the trail maker and drawing on it, for the suites that do.
//

import XCTest

extension XCTestCase {
    /// Answers the alert Save opens, the only place the maker asks what the
    /// trail is called. The field opens blank, so this types and does not
    /// replace.
    @MainActor
    func nameTheTrail(_ name: String, in app: XCUIApplication) {
        let prompt = app.alerts["Name Your Trail"]
        XCTAssertTrue(
            prompt.waitForExistence(timeout: UITestTimeout.navigation),
            "saving should ask what the trail is called"
        )
        let field = prompt.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: UITestTimeout.navigation))
        // Typed into the field the alert has focused: a tap on a field that
        // already has the keyboard opens the edit menu over it.
        field.typeText(name)
        // **The alert can move under the press.** On a freshly created
        // simulator the software keyboard hides while a name is typed and comes
        // back a moment later, carrying the alert up with it, and the press
        // lands on the dimmed screen behind. A press that landed has taken the
        // alert down, so it is made again only if the alert is still up.
        let save = prompt.buttons["Save"]
        save.tap()
        if !waitUntil(timeout: UITestTimeout.existence, { !prompt.exists }) {
            save.tap()
        }
    }

    /// Longer than the half second the app waits before a press drops a pin, so
    /// a loaded runner's late touch still counts.
    private static let pinDropPressDuration: TimeInterval = 0.8

    // Spots on the map, as fractions of it.
    // swiftlint:disable no_magic_numbers

    /// High on the map, clear of the sheet at every detent and of the controls
    /// on the leading edge, far enough apart to be three places at any zoom,
    /// and not on one line: a way back from the last to the first is ground the
    /// way out did not cover.
    static let trailSpots = [
        CGVector(dx: 0.45, dy: 0.20),
        CGVector(dx: 0.65, dy: 0.30),
        CGVector(dx: 0.50, dy: 0.42),
    ]

    // swiftlint:enable no_magic_numbers

    /// Launches the app, waits for its map, and opens the trail maker over it.
    @MainActor
    func launchTrailMaker(
        arguments: [String] = [],
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> (app: XCUIApplication, map: XCUIElement) {
        let app = launchApp(arguments: arguments)
        let map = element("trail-map", in: app)
        XCTAssertTrue(
            map.waitForExistence(timeout: UITestTimeout.navigation),
            "the map should be up before anything is drawn",
            file: file,
            line: line
        )
        openTrailMaker(in: app, file: file, line: line)
        return (app, map)
    }

    /// Opens the trail maker from the map's own pill.
    @MainActor
    func openTrailMaker(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let pill = element("map-trail-maker-button", in: app)
        XCTAssertTrue(
            pill.waitForExistence(timeout: UITestTimeout.existence),
            "the search screen should offer to make a trail",
            file: file,
            line: line
        )
        pill.tap()
        XCTAssertTrue(
            element("trail-draft-save", in: app).waitForExistence(
                timeout: UITestTimeout.navigation
            ),
            "tapping the pill should open the maker",
            file: file,
            line: line
        )
    }

    /// Puts a stop down at each offset. The first two fill the start and the
    /// destination, and every later one becomes the new end, as *Add Stop* does
    /// for a press off the drawn line.
    ///
    /// Two gestures a point: a press drops a pin, and the *Add Stop* on its
    /// sheet is what draws (``TrailPlaceSheet``). Each point's row is waited
    /// on, because a press that missed looks like one the app has not processed
    /// yet.
    @MainActor
    func drawTrailPoints(_ offsets: [CGVector], on map: XCUIElement, in app: XCUIApplication) {
        for (index, offset) in offsets.enumerated() {
            dropPin(at: offset, on: map)
            tapInPlaceSheet("trail-place-add-stop", in: app)
            let row = element("trail-draft-point-\(index + 1)", in: app)
            XCTAssertTrue(
                row.waitForExistence(timeout: UITestTimeout.navigation),
                "Add Stop should put point \(index + 1) down"
            )
        }
    }

    /// The route's length as VoiceOver hears it, which is how a stop's row says
    /// its distance: the first figure of the header's value.
    @MainActor
    func spokenTrailLength(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> String {
        let header = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Route"))
            .firstMatch
        let length = (header.value as? String ?? "").components(separatedBy: ", ")[0]
        XCTAssertFalse(length.isEmpty, "the header should say how long the route is", file: file, line: line)
        return length
    }

    /// Opens the trail maker and drops a pin, which opens its place card: a
    /// sheet that leaves the map and its controls live behind it.
    @MainActor
    @discardableResult func openMakersPlaceCard(in app: XCUIApplication) -> XCUIElement {
        let map = element("trail-map", in: app)
        XCTAssertTrue(map.waitForExistence(timeout: UITestTimeout.navigation))
        openTrailMaker(in: app)
        dropPin(at: Self.placeCardPinSpot, on: map)
        let card = element("trail-place-sheet", in: app)
        XCTAssertTrue(
            card.waitForExistence(timeout: UITestTimeout.navigation),
            "a press on the map should open the place card"
        )
        return card
    }

    /// High on the map, clear of the sheet and of the controls along the map's
    /// edges.
    private static let placeCardPinSpot = CGVector(dx: 0.5, dy: 0.25)

    /// Drops a pin, which takes a press and hold: a tap only closes the card
    /// that is up.
    @MainActor
    func dropPin(at offset: CGVector, on map: XCUIElement) {
        map.coordinate(withNormalizedOffset: offset).press(forDuration: Self.pinDropPressDuration)
    }

    /// Drags a route row onto `destination`, and drags it again if the list
    /// did not take it, until `moved` holds. Returns whether it ever did.
    ///
    /// Slow and held at both ends, because a reorder commits on the drop and a
    /// quick flick is over before the list has decided it was a drag. Even so a
    /// loaded machine can lose the gesture: the row is highlighted under the
    /// press and never follows the finger. So it is dragged again, but only
    /// when nothing moved.
    @MainActor
    func dragRouteRow(
        _ row: XCUIElement,
        to destination: XCUICoordinate,
        until moved: () -> Bool
    ) -> Bool {
        for _ in 0..<Self.routeRowDragAttempts {
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                forDuration: Self.routeRowLiftDuration,
                thenDragTo: destination,
                withVelocity: .slow,
                thenHoldForDuration: Self.routeRowDropHoldDuration
            )
            if waitUntil(moved) { return true }
        }
        return false
    }

    /// Enough to ride out a loaded runner's lost gesture.
    private static let routeRowDragAttempts = 3
    /// The press before the drag, and the hold after it: long enough for the
    /// list to lift the row, and to take the drop as a drop.
    private static let routeRowLiftDuration: TimeInterval = 1.2
    private static let routeRowDropHoldDuration: TimeInterval = 0.8

    /// Presses a button on the place sheet, and waits for the sheet to go if
    /// the button closes it, so that the next press lands on the map.
    @MainActor
    func tapInPlaceSheet(_ identifier: String, in app: XCUIApplication) {
        let button = element(identifier, in: app)
        XCTAssertTrue(
            button.waitForExistence(timeout: UITestTimeout.navigation),
            "a press on the map should open the place sheet offering \(identifier)"
        )
        button.tap()
        XCTAssertTrue(
            waitUntil { !element("trail-place-sheet", in: app).exists },
            "\(identifier) should close the place sheet"
        )
    }
}
