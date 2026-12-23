//
//  OrientationUITests+CommunityPreview.swift
//  OpenHikesUITests
//
//  A shared hike's preview through a turn of the phone.
//

import XCTest

extension OrientationUITests {
    /// Anywhere but the trailhead, where a preview built afresh puts the
    /// marker.
    private static let scrubbedFraction = 0.5

    /// Turning the phone keeps the page the preview had loaded, with the
    /// chart's marker where the hiker left it.
    ///
    /// The preview is drawn in the sheet in portrait and in the side panel in
    /// landscape, so a turn builds it again. Read once the other host's copy
    /// has gone: for a moment both are up, and the one going still holds what
    /// it had.
    @MainActor
    func testACommunityPreviewKeepsItsChartThroughRotation() {
        let app = startUpright { launchCommunity(scenario: .seeded) }
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)

        let chart = element("elevation-chart", in: app)
        XCTAssertTrue(scrollUntilVisible(chart, in: app), "precondition: the preview draws its chart")
        let atTrailhead = chart.value as? String
        chart.coordinate(withNormalizedOffset: CGVector(dx: Self.scrubbedFraction, dy: 0.5)).tap()
        XCTAssertTrue(waitUntilValueChanges(from: atTrailhead, on: chart), "precondition: a tap moves the marker")
        let scrubbed = chart.value as? String

        let charts = app.descendants(matching: .any).matching(identifier: "elevation-chart")
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            turn(app, to: orientation)
            XCTAssertTrue(
                waitUntil(timeout: UITestTimeout.navigation) { charts.count == 1 },
                "the preview is still open, in one host"
            )
            XCTAssertEqual(chart.value as? String, scrubbed, "with the marker where it was left")
        }
    }
}
