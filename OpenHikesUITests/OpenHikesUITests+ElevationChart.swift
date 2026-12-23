//
//  OpenHikesUITests+ElevationChart.swift
//  OpenHikesUITests
//
//  The tap half of the elevation chart's scrub; the drag half is in
//  `AccessibilityLabelUITests`.
//
//  Swift Charts' own selection gesture needs about a tenth of a second of
//  press, so a brisk tap would select nothing. `XCUICoordinate.tap()` is
//  briefer than any human one, so a chart that answers it answers every real
//  tap.

import XCTest

extension OpenHikesUITests {
    @MainActor
    func testTappingElevationChartMovesAndKeepsTheTracker() {
        let app = launchApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
        ])
        openHikeDetail(in: app)

        let chart = element("elevation-chart", in: app)
        XCTAssertTrue(chart.waitForExistence(timeout: UITestTimeout.existence))
        let initial = chart.value as? String ?? ""
        XCTAssertFalse(initial.isEmpty)

        chart.coordinate(withNormalizedOffset: CGVector(dx: Self.laterChartPosition, dy: 0.5)).tap()
        XCTAssertTrue(
            waitUntilValueChanges(from: initial, on: chart),
            "a tap must move the tracker and retain its readout after release"
        )
        let firstTap = chart.value as? String ?? ""

        chart.coordinate(withNormalizedOffset: CGVector(dx: Self.earlierChartPosition, dy: 0.5)).tap()
        XCTAssertTrue(
            waitUntilValueChanges(from: firstTap, on: chart),
            "a second tap must move the tracker to the newly tapped distance"
        )
        XCTAssertNotEqual(chart.value as? String, initial)
    }

    private static let laterChartPosition = 0.7
    private static let earlierChartPosition = 0.3
}
