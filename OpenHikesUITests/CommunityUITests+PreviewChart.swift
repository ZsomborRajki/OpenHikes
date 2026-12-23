//
//  CommunityUITests+PreviewChart.swift
//  OpenHikesUITests
//
//  A stranger's elevation chart moves a dot on the map behind it, as a hike's
//  own chart does: see `MapCommunityPreviewHighlight.swift`. The unit suites
//  hold the browser's half and the map's; only here is the preview screen
//  between them.
//

import XCTest

extension CommunityUITests {
    /// The dot stands at the trailhead when the preview opens, and a tap in the
    /// middle of the chart moves it. A tap, for the reason
    /// `OpenHikesUITests+ElevationChart.swift` gives.
    @MainActor
    func testScrubbingAPreviewsChartMovesItsDotOnTheMap() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)

        let chart = element("elevation-chart", in: app)
        XCTAssertTrue(
            scrollUntilVisible(chart, in: app),
            "precondition: a published hike's preview draws its elevation chart"
        )
        let dot = element("community-preview-highlight", in: app)
        XCTAssertTrue(
            dot.waitForExistence(timeout: UITestTimeout.existence),
            "the chart's marker stands at the trailhead, and so should its dot on the map"
        )
        let atTrailhead = dot.frame

        chart.coordinate(withNormalizedOffset: CGVector(dx: Self.middleOfTheChart, dy: 0.5)).tap()

        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) { dot.exists && dot.frame != atTrailhead },
            "the middle of the chart is somewhere else along the line, and the dot should go there"
        )
    }

    private static let middleOfTheChart = 0.5
}
