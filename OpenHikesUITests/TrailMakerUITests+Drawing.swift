//
//  TrailMakerUITests+Drawing.swift
//  OpenHikesUITests
//
//  Drawing a route with a finger: the button on the map, the paywall it
//  opens without OpenHikes Pro, a line that fills the route, and the second
//  finger that gives the map back its pinch.
//
//  Under automation nothing routes and no graph is read, so a drawn line is
//  kept as the stops it passes — its two ends, on a straight drag. Which
//  paths a line follows is arithmetic over coordinates, asserted in
//  `TrailStrokeMatcherTests`; what is driven here is the wiring a suite
//  cannot reach, from a finger on the glass to the rows of the route.
//

import XCTest

extension TrailMakerUITests {
    // Spots on the window, as fractions of it.
    // swiftlint:disable no_magic_numbers

    /// Where the drawn line begins and ends: in the top half of the map,
    /// clear of the sheet and of the controls on either edge, as
    /// ``TrailMakerUITests``'s presses are.
    private static let strokeStart = CGVector(dx: 0.35, dy: 0.30)
    private static let strokeEnd = CGVector(dx: 0.65, dy: 0.18)
    /// A stop put down before a line is drawn, well clear of the line.
    private static let markSpot = CGVector(dx: 0.50, dy: 0.42)
    /// Long enough for the map's own recognizers to have given the touch up
    /// to the drawing, and well short of the press that drops a pin.
    private static let strokeLiftDuration: TimeInterval = 0.1
    /// Where two fingers pinch: between the stroke's spots, above the mark.
    private static let pinchSpot = CGVector(dx: 0.50, dy: 0.27)
    /// How far each finger of the pinch travels, in points: several times
    /// what a finger moves before it is drawing, and enough to zoom the
    /// mark out from under its spot.
    private static let pinchTravel: CGFloat = 96
    /// How long after the first finger the second lands: the first is past
    /// its half-way point by then.
    private static let secondFingerDelay = 0.35

    // swiftlint:enable no_magic_numbers

    /// The button is the maker's, and stands where the record button does:
    /// on the map's leading edge, above the credit line. The credit line
    /// rides on the sheet, and the maker's sheet stands taller than the
    /// library's, so the height is measured from the line and never from
    /// the window.
    @MainActor
    func testTheDrawButtonIsOfferedInTheMaker() {
        let app = launchApp(arguments: ["--ui-test-entitled"])
        let draw = element("map-draw-route-button", in: app)
        let record = element("record-hike-button", in: app)
        let credit = element("map-attribution", in: app)
        XCTAssertTrue(record.waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertTrue(credit.waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertFalse(draw.exists && draw.isHittable, "nothing is drawn on the main map")
        let leadingEdge = record.frame.minX
        let lift = credit.frame.minY - record.frame.maxY

        openTrailMaker(in: app)

        XCTAssertTrue(
            waitUntil { draw.exists && draw.isHittable },
            "the maker should offer to draw the route"
        )
        XCTAssertEqual(draw.label, "Draw Route")
        XCTAssertEqual(draw.frame.minX, leadingEdge, accuracy: 1, "on the leading edge, where record stands")
        XCTAssertTrue(
            waitUntil { abs(credit.frame.minY - draw.frame.maxY - lift) <= 1 },
            "and as far above the credit line as record stands: \(credit.frame.minY - draw.frame.maxY) for \(lift)"
        )
    }

    /// Drawing is behind OpenHikes Pro: without it the button opens the
    /// paywall, which names it, and the map still pans.
    @MainActor
    func testTheDrawButtonOpensThePaywallWithoutPro() {
        let app = launchApp()
        openTrailMaker(in: app)
        let draw = element("map-draw-route-button", in: app)
        XCTAssertTrue(waitUntil { draw.exists && draw.isHittable })

        draw.tap()

        XCTAssertTrue(
            element("map-paywall", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "a tap without the subscription should open the paywall"
        )
        XCTAssertTrue(
            app.staticTexts["Draw Routes"].waitForExistence(timeout: UITestTimeout.existence)
                || app.descendants(matching: .any)["Draw Routes"].exists,
            "the paywall should list what was asked for"
        )
        XCTAssertFalse(draw.isSelected, "nothing was turned on")
        XCTAssertFalse(
            element("trail-draft-drawing-hint", in: app).exists,
            "and the maker does not say it is drawing"
        )
    }

    /// The feature end to end: turn drawing on, draw a line, and the route's
    /// two fields are filled with nothing else pressed.
    @MainActor
    func testDrawingALineFillsTheStartAndTheDestination() {
        let app = launchApp(arguments: ["--ui-test-entitled"])
        let map = element("trail-map", in: app)
        XCTAssertTrue(map.waitForExistence(timeout: UITestTimeout.navigation))
        openTrailMaker(in: app)
        let draw = element("map-draw-route-button", in: app)
        XCTAssertTrue(waitUntil { draw.exists && draw.isHittable })
        let save = element("trail-draft-save", in: app)
        XCTAssertFalse(save.isEnabled)

        draw.tap()
        XCTAssertTrue(waitUntil { draw.isSelected }, "the button should say drawing is on")
        XCTAssertTrue(
            element("trail-draft-drawing-hint", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the maker should say what a finger does now"
        )

        drawLine(on: map)

        XCTAssertTrue(
            element("trail-draft-point-2", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the line's two ends should be the start and the destination"
        )
        XCTAssertFalse(
            element("trail-draft-open-start", in: app).exists
                || element("trail-draft-open-destination", in: app).exists,
            "neither field is left to fill"
        )
        XCTAssertTrue(element("trail-draft-length", in: app).exists)
        XCTAssertTrue(save.isEnabled, "a drawn line is a trail")
        XCTAssertFalse(
            element("trail-place-sheet", in: app).exists,
            "a finger that draws drops no pin"
        )

        // Off again, and the map is the maker's as it was.
        draw.tap()
        XCTAssertTrue(waitUntil { !draw.isSelected })
        XCTAssertTrue(waitUntil { !element("trail-draft-drawing-hint", in: app).exists })
    }

    /// One finger means one thing: while it draws, the map under it stays
    /// where it was. A stop put down first is the mark that shows it: a
    /// press that finds the stop under it opens the stop's card, and one
    /// that finds open map drops a pin and offers to add it.
    @MainActor
    func testADrawingFingerDoesNotMoveTheMap() {
        let app = launchApp(arguments: ["--ui-test-entitled"])
        let map = element("trail-map", in: app)
        XCTAssertTrue(map.waitForExistence(timeout: UITestTimeout.navigation))
        openTrailMaker(in: app)
        drawTrailPoints([Self.markSpot], on: map, in: app)
        let draw = element("map-draw-route-button", in: app)
        XCTAssertTrue(waitUntil { draw.exists && draw.isHittable })
        draw.tap()
        XCTAssertTrue(waitUntil { draw.isSelected })

        drawLine(on: map)

        // Begun away from the stop, so the line is added after it.
        XCTAssertTrue(
            element("trail-draft-point-3", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the line should add its two ends to the route"
        )
        dropPin(at: Self.markSpot, on: map)
        XCTAssertTrue(
            element("trail-place-remove-stop", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the stop should still be under the spot it was put down at"
        )
        XCTAssertFalse(
            element("trail-place-add-stop", in: app).exists,
            "a map that moved would have left open ground there, and a pin to add"
        )
    }

    /// Two fingers are the map's, however they arrive. A hand rarely lands
    /// both at once: one comes down, is already moving, and the other
    /// follows. The line under the first is given up and nothing of it
    /// reaches the route, which has no undo to take it back with, and the
    /// map zooms as it does with drawing off.
    @MainActor
    func testASecondFingerTakesTheMapBackFromADrawingFinger() {
        let app = launchApp(arguments: ["--ui-test-entitled"])
        let map = element("trail-map", in: app)
        XCTAssertTrue(map.waitForExistence(timeout: UITestTimeout.navigation))
        openTrailMaker(in: app)
        drawTrailPoints([Self.markSpot], on: map, in: app)
        let draw = element("map-draw-route-button", in: app)
        XCTAssertTrue(waitUntil { draw.exists && draw.isHittable })
        draw.tap()
        XCTAssertTrue(waitUntil { draw.isSelected })

        let screen = XCUIScreen.main
        let display = ScreenshotDisplay(screen: screen, image: screen.screenshot().image, windowSize: app.frame.size)
        XCTAssertTrue(ScreenshotDisplayGesture.spread(
            around: map.coordinate(withNormalizedOffset: Self.pinchSpot).screenPoint,
            by: Self.pinchTravel,
            secondFingerAfter: Self.secondFingerDelay,
            on: display
        ))

        // Drawing off again is what must follow the gesture, so whatever
        // the first finger's line was going to add is on the route by now.
        draw.tap()
        XCTAssertTrue(waitUntil { !draw.isSelected })
        XCTAssertTrue(element("trail-draft-point-1", in: app).exists)
        XCTAssertFalse(
            element("trail-draft-point-2", in: app).exists,
            "the first finger's line must not reach the route"
        )
        dropPin(at: Self.markSpot, on: map)
        XCTAssertTrue(
            element("trail-place-add-stop", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the pinch should have zoomed the map, and taken the stop out from under its spot"
        )
        XCTAssertFalse(element("trail-place-remove-stop", in: app).exists)
    }

    /// One straight drag between the two spots.
    @MainActor
    private func drawLine(on map: XCUIElement) {
        map.coordinate(withNormalizedOffset: Self.strokeStart).press(
            forDuration: Self.strokeLiftDuration,
            thenDragTo: map.coordinate(withNormalizedOffset: Self.strokeEnd)
        )
    }
}
