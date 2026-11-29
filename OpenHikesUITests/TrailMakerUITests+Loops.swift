//
//  TrailMakerUITests+Loops.swift
//  OpenHikesUITests
//
//  Where *Add Stop* says a stop will go, and the route that goes back to its
//  start: the two things a loop could not be drawn without.
//
//  Under automation nothing routes and nothing names, so every leg is the
//  straight line between its ends and every row reads its role — which is
//  what makes the lengths and the labels here assertable.
//

import XCTest

extension TrailMakerUITests {
    /// Three presses that are not on one line, so the way back is ground the
    /// way out did not cover. The offsets ``TrailMakerUITests`` draws with.
    private static let loopFirstX = 0.45
    private static let loopFirstY = 0.20
    private static let loopSecondX = 0.65
    private static let loopSecondY = 0.30
    private static let loopThirdX = 0.50
    private static let loopThirdY = 0.42
    private static let loopPoints: [CGVector] = [
        CGVector(dx: loopFirstX, dy: loopFirstY),
        CGVector(dx: loopSecondX, dy: loopSecondY),
        CGVector(dx: loopThirdX, dy: loopThirdY),
    ]

    /// The card says where the stop will go before its button is pressed, and
    /// the button then does that: a press off the drawn line is the new end.
    @MainActor
    func testACardSaysWhereItsStopWillGoAndPutsItThere() {
        let app = launchApp()
        let map = element("trail-map", in: app)
        XCTAssertTrue(map.waitForExistence(timeout: UITestTimeout.navigation))
        openTrailMaker(in: app)
        drawTrailPoints(Array(Self.loopPoints.prefix(2)), on: map, in: app)
        let length = element("trail-draft-length", in: app).label

        dropPin(at: Self.loopPoints[2], on: map)

        let hint = element("trail-place-placement", in: app)
        XCTAssertTrue(
            hint.waitForExistence(timeout: UITestTimeout.navigation),
            "a dropped pin's card should say where its stop will go"
        )
        XCTAssertTrue(hint.label.contains("New end of the route"), "off the line is onto the end, said first")
        // The dashed leg is the map's to draw and nothing a query can find, so
        // it is kept as evidence instead.
        attachEvidence("Where a stop will go", of: app)

        tapInPlaceSheet("trail-place-add-stop", in: app)

        let third = element("trail-draft-point-3", in: app)
        XCTAssertTrue(third.waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertTrue(third.label.contains("Destination"), "the new stop is where the route ends now")
        // The old destination is a stop on the way, called by its pin's
        // number, and still sits at the length the route had.
        let second = element("trail-draft-point-2", in: app)
        XCTAssertTrue(second.label.contains("Stop 2"))
        XCTAssertTrue(
            (second.value as? String ?? "").contains(length),
            "a stop put in before it would have moved row two short of \(length)"
        )
    }

    /// *Back to Start* closes the route into a loop with a leg and no point,
    /// and its ✕ opens it again.
    @MainActor
    func testBackToStartClosesTheLoopAndOpensItAgain() {
        let app = launchApp()
        let map = element("trail-map", in: app)
        XCTAssertTrue(map.waitForExistence(timeout: UITestTimeout.navigation))
        openTrailMaker(in: app)
        drawTrailPoints(Self.loopPoints, on: map, in: app)
        let length = element("trail-draft-length", in: app)
        let open = length.label

        let offer = element("trail-draft-return", in: app)
        XCTAssertTrue(
            offer.waitForExistence(timeout: UITestTimeout.existence),
            "a route of three points should offer the way back to its start"
        )
        offer.tap()

        XCTAssertTrue(
            element("trail-draft-returns", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "Back to Start should become the route's last row"
        )
        XCTAssertTrue(
            waitUntilLabelChanges(from: open, on: length),
            "the way back is part of the route's length"
        )
        XCTAssertFalse(
            element("trail-draft-point-4", in: app).exists,
            "a loop is a leg more, not a point more"
        )
        XCTAssertTrue(
            element("trail-draft-point-3", in: app).label.contains("Stop 3"),
            "the last point of a loop is a stop, since the route does not end there"
        )
        attachEvidence("A closed loop", of: app)

        element("trail-draft-return-remove", in: app).tap()

        XCTAssertTrue(
            offer.waitForExistence(timeout: UITestTimeout.navigation),
            "opening the loop should offer the way back again"
        )
        XCTAssertTrue(waitUntil { length.label == open }, "and the route is the length it was")
    }

    @MainActor
    private func attachEvidence(_ name: String, of app: XCUIApplication) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
