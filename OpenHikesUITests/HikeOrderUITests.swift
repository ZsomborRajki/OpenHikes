//
//  HikeOrderUITests.swift
//  OpenHikesUITests
//
//  Dragging a hike up the list, and the list still saying so afterwards. That a
//  press and a drag reorder a `List` at all is SwiftUI's to do, and only a
//  running app shows it.
//

import XCTest

/// Enough rows to drag past several and still see both ends of the list.
///
/// At file scope: a stored property makes the class main-actor isolated under
/// `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, and `XCTestCase`'s initializers
/// are not.
private let seededHikeCount = 4

nonisolated final class HikeOrderUITests: XCTestCase {
    @MainActor
    func testALongPressDragMovesAHikeUpTheList() {
        let app = launchApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-seed-hikes=\(seededHikeCount)",
        ])

        // Seeded newest-first, so "Seeded Trail 1" is the row on top and
        // "Seeded Trail 3" is two below it.
        let top = awaitHikeRow(titled: "Seeded Trail 1", in: app)
        let third = awaitHikeRow(titled: "Seeded Trail 3", in: app)
        XCTAssertLessThan(
            top.frame.minY,
            third.frame.minY,
            "the seeded hikes should start in date order, newest first"
        )

        // Two steps. `List` reorders only in edit mode, and a bare long press
        // on a row fires the button under it and opens the hike. The context
        // menu is the press that does neither.
        third.press(forDuration: 1.0)
        let reorder = app.buttons["Reorder Hikes"]
        XCTAssertTrue(
            reorder.waitForExistence(timeout: UITestTimeout.existence),
            "a long press should offer to reorder the list"
        )
        reorder.tap()
        XCTAssertTrue(
            app.buttons["hike-order-done-button"].waitForExistence(timeout: UITestTimeout.existence),
            "taking the offer should put the list into reorder mode"
        )
        // A slow drag with a hold at the end, because a reorder is committed on
        // the drop and a flick is over before the list has decided anything.
        // The trailing edge is where the grabber is.
        let grabber = third.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
        let above = top.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.0))
        grabber.press(
            forDuration: 0.8,
            thenDragTo: above,
            withVelocity: .slow,
            thenHoldForDuration: 0.8
        )

        XCTAssertTrue(
            waitUntil {
                hikeRow(titled: "Seeded Trail 3", in: app).frame.minY
                    < hikeRow(titled: "Seeded Trail 1", in: app).frame.minY
            },
            "the dragged hike should have come to rest above the row it was dropped on"
        )

        // Leaving reorder mode, which is the only way back to tapping a row:
        // while it is on, the sort menu's place is taken by *Done*.
        app.buttons["hike-order-done-button"].tap()

        // There only once the order is the hiker's own.
        XCTAssertTrue(
            app.buttons["hike-order-button"].waitForExistence(timeout: UITestTimeout.existence),
            "a hand-ordered list should offer the way back to date order"
        )
        XCTAssertLessThan(
            hikeRow(titled: "Seeded Trail 3", in: app).frame.minY,
            hikeRow(titled: "Seeded Trail 1", in: app).frame.minY,
            "the order should survive leaving reorder mode"
        )
    }
}
