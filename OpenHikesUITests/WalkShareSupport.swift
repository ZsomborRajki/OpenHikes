//
//  WalkShareSupport.swift
//  OpenHikesUITests
//
//  The way onto a walk's share card, for the suites that go there.
//
//  Its own file for the reason `PlaceSupport.swift` is one: ``WalkUITests``
//  is what drags the boxes about, and ``AccessibilityUITests`` needs only the
//  way in.
//

import XCTest

extension XCTestCase {
    /// The fixture hike with one walk along half of it and two photographs to
    /// put the card on.
    @MainActor
    func launchWalkShare() -> XCUIApplication {
        launchApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-seed-walks=HalfLoop",
            "--ui-test-seed-photos=2",
        ])
    }

    /// From the hike's walk history to the summary of its newest walk.
    /// Returns the summary's *Share*, which is there once the summary is.
    @MainActor
    @discardableResult func openWalkSummary(in app: XCUIApplication) -> XCUIElement {
        openHikeDetail(in: app)
        app.segmentedControls["walk-segment"].buttons["History"].tap()
        let row = app.descendants(matching: .any).matching(identifier: "walk-row").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: UITestTimeout.existence))
        row.tap()

        let share = app.buttons["walk-share"]
        XCTAssertTrue(share.waitForExistence(timeout: UITestTimeout.navigation))
        return share
    }

    /// From the hike's walk history to *Share* on the walk's summary, which
    /// opens the card on the first of the hike's photographs, with the rest
    /// in the strip beside it. Returns the stats box, which is there once the
    /// card is.
    @MainActor
    @discardableResult func openWalkShare(in app: XCUIApplication) -> XCUIElement {
        openWalkSummary(in: app).tap()
        return waitForWalkShareCard(in: app)
    }

    /// The card, once it is up and on a picture. Returns the stats box.
    @MainActor
    @discardableResult func waitForWalkShareCard(in app: XCUIApplication) -> XCUIElement {
        let stats = walkShareBox(.stats, in: app)
        XCTAssertTrue(stats.waitForExistence(timeout: UITestTimeout.navigation), "Share opens straight on the card")
        let first = app.buttons["walk-share-photo-0"]
        XCTAssertTrue(first.waitForExistence(timeout: UITestTimeout.navigation), "the hike's photos are offered")
        XCTAssertTrue(waitUntilSelected(first), "and the card is on the first of them")
        return stats
    }

    @MainActor
    func walkShareBox(_ box: WalkShareBoxIdentifier, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "walk-share-box-\(box.rawValue)").firstMatch
    }
}

/// The boxes on the card, by the name their identifiers carry.
nonisolated enum WalkShareBoxIdentifier: String {
    case elevation = "elevation"
    case route = "route"
    case stats = "stats"
}
