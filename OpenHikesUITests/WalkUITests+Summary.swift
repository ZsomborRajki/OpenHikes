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

    /// A touch on the graph says, to VoiceOver as well, whether the point
    /// under it was hiked, and the point stays under the tracker while a
    /// screen is pushed over the summary: *Map Modes* leads to one, and
    /// coming back from it starts the summary's work again.
    @MainActor
    func testSummaryKeepsItsScrubbedPointUnderAPushedScreen() {
        // With photographs, which the share card further down opens on.
        let app = launchWalkShare()
        openWalkSummary(in: app)

        let chart = element("elevation-chart", in: app)
        XCTAssertTrue(chart.waitForExistence(timeout: UITestTimeout.existence))
        let showOnMap = app.buttons["walk-show-on-map"]
        XCTAssertTrue(waitUntil { showOnMap.isEnabled }, "the trail should be read")
        let opened = chart.value as? String

        chart.coordinate(withNormalizedOffset: CGVector(dx: Self.leftOutChartPosition, dy: 0.5)).tap()
        XCTAssertTrue(waitUntilValueChanges(from: opened, on: chart), "a tap moves the tracker")
        let leftOut = chart.value as? String ?? ""
        XCTAssertTrue(leftOut.hasSuffix("Not hiked"), "the half the walk left out is spoken as that: \(leftOut)")

        chart.coordinate(withNormalizedOffset: CGVector(dx: Self.hikedChartPosition, dy: 0.5)).tap()
        XCTAssertTrue(waitUntilValueChanges(from: leftOut, on: chart))
        let scrubbed = chart.value as? String ?? ""
        XCTAssertTrue(scrubbed.hasSuffix(", Hiked"), "and the half it covered as hiked: \(scrubbed)")

        // *Show on Map* lowers the sheet, which is what brings the map's
        // own controls within reach.
        showOnMap.tap()
        openOfflineMaps(in: app)
        popScreen(in: app)
        XCTAssertTrue(
            app.navigationBars["Hike Summary"].waitForExistence(timeout: UITestTimeout.navigation),
            "Back from Offline Maps is the summary"
        )
        // Through the share card and back before looking: the summary's
        // work starts again as it reappears, and a tracker it stood at the
        // walk's furthest point again would be there long before this.
        app.buttons["walk-share"].tap()
        waitForWalkShareCard(in: app)
        tapWhenReady(app.buttons["Close"])
        XCTAssertTrue(chart.waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertEqual(
            chart.value as? String,
            scrubbed,
            "the tracker should still be where it was scrubbed to"
        )
    }

    private static let leftOutChartPosition = 0.8
    private static let hikedChartPosition = 0.25
}
