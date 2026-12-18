//
//  WalkUITests+Summary.swift
//  OpenHikesUITests
//
//  A walk's summary as a screen of its own: the trail's graph it leads with,
//  and the hike's photographs at its foot.
//
//  Not a second test class, for the reason `WalkUITests+Share` gives: these
//  are `WalkUITests` methods, and `--suite WalkUITests` still selects them.
//  A seeded walk, so nothing here paces a simulated location.
//

import XCTest

extension WalkUITests {
    /// A walk's summary leads with the trail's graph, as the hike's own
    /// screen does, and shows the hike's photographs in that screen's own
    /// section: a hike with none offers to find some there too, and what is
    /// found lands in the summary's strip.
    @MainActor
    func testSummaryLeadsWithTheGraphAndFindsPhotos() {
        let app = launchApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-seed-walks=HalfLoop",
            "--ui-test-photo-library=3",
        ])
        openWalkSummary(in: app)

        XCTAssertTrue(
            element("elevation-chart", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the summary leads with the trail's profile"
        )
        XCTAssertTrue(element("walk-completion", in: app).exists, "under how much of it was hiked")
        let showOnMap = app.buttons["walk-show-on-map"]
        XCTAssertTrue(showOnMap.exists, "Show on Map is in the bar")
        XCTAssertTrue(
            waitUntil { showOnMap.isEnabled },
            "and live once the trail is read, for a trail that has not changed since the walk"
        )

        let discover = element("photo-discovery-button", in: app)
        XCTAssertTrue(
            scrollIntoView(discover, in: app),
            "a hike with no photographs offers to find some from its summary"
        )
        discover.tap()
        XCTAssertTrue(
            element("photo-discovery-grid", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the search is presented over the summary"
        )
        element("photo-discovery-add-button", in: app).tap()
        XCTAssertTrue(
            element("hike-photo-strip", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "and what it adds lands in the summary's own strip"
        )
        XCTAssertTrue(
            app.navigationBars["Hike Summary"].exists,
            "with the summary still the screen on top"
        )
    }
}
