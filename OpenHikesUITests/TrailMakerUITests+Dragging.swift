//
//  TrailMakerUITests+Dragging.swift
//  OpenHikesUITests
//
//  Moving a stop with a finger held on its pin. Whether a real press takes the
//  pin, and keeps MapKit from panning with it, no unit test can say.
//

import XCTest

extension TrailMakerUITests {
    // Spots on the map, as fractions of it, and a time.
    // swiftlint:disable no_magic_numbers

    /// Clear of the other stop, the sheet and the controls on either edge.
    private static let draggedSpot = CGVector(dx: 0.35, dy: 0.36)
    /// Longer than a finger has to rest on a stop, and shorter than the press
    /// that drops a pin.
    private static let grabPress: TimeInterval = 0.4

    // swiftlint:enable no_magic_numbers

    /// Asked of the map, by what a press finds under each spot: the card a drag
    /// leaves up covers the maker's own figures.
    @MainActor
    func testDraggingAStopMovesItAndNotTheMap() {
        let (app, map) = launchTrailMaker()
        let spots = Array(Self.trailSpots.prefix(2))
        drawTrailPoints(spots, on: map, in: app)

        map.coordinate(withNormalizedOffset: spots[0])
            .press(forDuration: Self.grabPress, thenDragTo: map.coordinate(withNormalizedOffset: Self.draggedSpot))

        let title = element("trail-place-title", in: app)
        dropPin(at: spots[0], on: map)
        XCTAssertTrue(
            element("trail-place-add-stop", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the stop should have left open ground where it was"
        )
        dropPin(at: Self.draggedSpot, on: map)
        XCTAssertTrue(waitUntil { title.label == "Start" }, "the stop should be where the finger lifted")
        dropPin(at: spots[1], on: map)
        XCTAssertTrue(
            waitUntil { title.label == "Destination" },
            "the other stop should still be under the spot it was put down at, or the map moved"
        )
    }
}
