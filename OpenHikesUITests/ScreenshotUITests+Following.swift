//
//  ScreenshotUITests+Following.swift
//  OpenHikesUITests
//
//  App Store frame 04, a trail followed from where the hiker is standing.
//

import CoreLocation
import XCTest

extension ScreenshotUITests {
    /// A point of the fixture's own line, 5.9 km along its 10.7, so that the
    /// match is the walk's and not a guess.
    private static let partWayLatitude = 47.567725
    private static let partWayLongitude = 12.963823
    private static let partWayAlong = CLLocationCoordinate2D(latitude: partWayLatitude, longitude: partWayLongitude)

    /// The hike's screen with a position on the trail: the hiker's dot on the
    /// line, the chart's tracker where they are, and *Live Progress* under it.
    ///
    /// A single fix, so no walk starts: that takes the hiker moving along the
    /// line, and the card would then be the walk's.
    @MainActor
    func testCapturesFollowingTheTrail() {
        let app = makeApp(arguments: Self.arguments([
            "--ui-test-enable-location",
            "--ui-test-import-gpx=\(Self.routeFixture)",
            "--ui-test-weather",
            Self.routeHueArgument,
        ]))
        // No `resetAuthorizationStatus`: the script grants location before the
        // run, so no prompt lands on this frame's first gesture. The monitor is
        // for a run started some other way.
        addLocationPermissionMonitor()
        setSimulatedLocation(Self.partWayAlong)
        defer { XCUIDevice.shared.location = nil }

        launch(app)
        showMap(of: .following, in: app)
        openHikeDetail(in: app, titled: Self.routeTitle)
        let progress = element("trail-progress", in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) { progress.label == "Live Progress" },
            "following should match the hiker onto the line — the card said \"\(progress.label)\""
        )
        XCTAssertTrue(
            scrollIntoView(element("elevation-chart", in: app), in: app),
            "the hike should draw its elevation chart"
        )
        capture(as: .following, of: app)
    }
}
