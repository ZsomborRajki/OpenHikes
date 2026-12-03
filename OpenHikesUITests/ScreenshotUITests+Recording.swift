//
//  ScreenshotUITests+Recording.swift
//  OpenHikesUITests
//
//  App Store frame 02, a recording under way, in a file of its own for the
//  reason most frames have one: `ScreenshotUITests.swift` is at the length
//  the linter allows, and an extension keeps it inside the one suite
//  `Scripts/screenshots.sh` runs.
//

import CoreLocation
import XCTest

extension ScreenshotUITests {
    /// Where the walker is when the frame is shot: a few metres on from the
    /// last point the seeded recording holds, along the fixture's own line,
    /// at its height. Close enough to the last point that the recorder takes
    /// it as the next step of the same walk.
    private static let walkerLatitude = 47.578153
    private static let walkerLongitude = 12.968470
    private static let walkerCoordinate = CLLocationCoordinate2D(latitude: walkerLatitude, longitude: walkerLongitude)
    private static let walkerAltitude: CLLocationDistance = 1322

    /// Fewer points than the seeded stretch holds, so a count above it means
    /// the recording on screen is the recovered one rather than a new one.
    private static let recoveredPointFloor = 100
    private static let recordingFrameMargin: CGFloat = 0.07
    private static let recordingPanPress: TimeInterval = 0.1
    private static let recordingMinimumPan: CGFloat = 20

    /// A recording two hours in, half way up the climb to the alm.
    ///
    /// The figures are the whole point of the screen, so the recording is a
    /// real one rather than one just started: `--ui-test-seed-recording`
    /// leaves the journal of the walk's first four kilometres, with the
    /// file's own clock and heights, and the recorder's recovery resumes it —
    /// see `SeededRecordingFixture`. The frame used to walk twenty fixes in
    /// here, 22 m apart every four seconds, and read 18 km/h, no climb, and a
    /// line along a village street.
    ///
    /// The recording's capsule on the map is what opens it, as it opens a
    /// recording for a hiker — and is waited on, because it is there only
    /// once the recovery has the recording under way again.
    ///
    /// Second in the set, because recording is what a hiking app is opened
    /// for, and on OpenHikes Terrain Dark: under the dark sheet the frame is
    /// one dark picture with the red line lit in it, beside the pale hero in
    /// a search result. The map is chosen before the recording is opened,
    /// while its button is still on the map.
    @MainActor
    func testCapturesRecordingAHike() {
        let app = makeApp(arguments: Self.arguments(for: .recording, [
            "--ui-test-enable-location",
            "--ui-test-weather",
            "--ui-test-seed-recording=\(Self.routeFixture)",
            Self.routeHueArgument,
        ]))
        // No `resetAuthorizationStatus`: the script grants location before the
        // run, so no prompt lands on this frame's first gesture. The monitor
        // stays for a run started some other way.
        addLocationPermissionMonitor()
        XCUIDevice.shared.location = XCUILocation(
            location: CLLocation(
                coordinate: Self.walkerCoordinate,
                altitude: Self.walkerAltitude,
                horizontalAccuracy: UITestFixture.simulatedAccuracy,
                verticalAccuracy: UITestFixture.simulatedAccuracy,
                timestamp: .now
            )
        )
        defer { XCUIDevice.shared.location = nil }

        launch(app)
        let capsule = element("activity-capsule-status", in: app)
        XCTAssertTrue(
            capsule.waitForExistence(timeout: UITestTimeout.trace),
            "the seeded recording should have been recovered and resumed"
        )
        showMap(of: .recording, in: app)
        capsule.tap()
        XCTAssertTrue(
            app.navigationBars["Record Hike"].waitForExistence(timeout: UITestTimeout.navigation),
            "the record button should open the recording under way"
        )
        let points = element("recording-point-count", in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) {
                (Int(points.value as? String ?? "") ?? 0) > Self.recoveredPointFloor
            },
            "the recording screen should be the recovered walk's"
        )
        // The recovery says so, truthfully, in an orange card over the
        // figures. A hiker closes it once; the frame is of the screen after.
        let notice = element("recording-recovery-dismiss", in: app)
        XCTAssertTrue(notice.waitForExistence(timeout: UITestTimeout.existence), "a resumed recording says so")
        notice.tap()
        XCTAssertTrue(notice.waitForNonExistence(timeout: UITestTimeout.existence), "and closes when asked")
        frameRecordedLine(in: app)
        capture(as: .recording, of: app)
    }

    /// Fits the red stroke into the map above the measured sheet. Collapsing
    /// it temporarily exposes the map's center for two-finger zoom-out taps;
    /// the original detent is restored before the capture.
    ///
    /// The sheet is not lowered for the fingers' sake alone, so leaving it up
    /// and tapping the map above it does not do. The walker's dot stands
    /// under the sheet's top edge, and each zoom draws the line in towards
    /// it: tried on the 6.9" phone, the taps left no red above the sheet to
    /// measure.
    @MainActor
    private func frameRecordedLine(in app: XCUIApplication) {
        let window = windowFrame(of: app)
        let original = openMapArea(in: app)
        let panel = isPanelBesideTheMap(in: app)
        let margin = min(original.width, original.height) * Self.recordingFrameMargin
        let weather = element("weather-badge", in: app)
        let top = max(original.minY + margin, weather.exists ? weather.frame.maxY + margin : original.minY)
        let target = CGRect(
            x: original.minX + margin,
            y: top,
            width: original.width - margin * 2,
            height: original.maxY - top - margin
        )
        collapseSheet(in: app)
        defer {
            if !panel { restoreRecordingSheet(in: app, top: original.maxY, window: window) }
        }
        let visible = openMapArea(in: app).insetBy(dx: 2, dy: 2)
        let display = screenshotDisplay(in: app)
        for _ in 0..<10 {
            guard let bounds = recordedLineBounds(within: visible, on: display) else {
                XCTFail("the recovered recording should draw a red line on the map")
                return
            }
            if target.contains(bounds) { return }
            let clipped = !visible.insetBy(dx: margin, dy: margin).contains(bounds)
            if clipped || bounds.width > target.width || bounds.height > target.height {
                zoomRecordingMapOut(in: app)
            } else {
                panRecordedLine(in: app, from: bounds, into: target, within: visible.insetBy(dx: margin, dy: margin))
            }
        }
        attachScreenshotEvidence(named: "Recording line did not fit", in: app)
        XCTFail("the recording’s line should fit above the sheet before capture")
    }

    @MainActor
    private func panRecordedLine(
        in app: XCUIApplication, from bounds: CGRect, into target: CGRect, within area: CGRect
    ) {
        let dx = target.midX - bounds.midX
        let dy = target.midY - bounds.midY
        // A correction shorter than MapKit's touch slop becomes a tap.
        // Another zoom creates enough slack to frame the line without one.
        guard hypot(dx, dy) >= Self.recordingMinimumPan else {
            zoomRecordingMapOut(in: app)
            return
        }
        let anchor = CGPoint(
            x: area.minX + area.width * (dx > 0 ? 0.25 : 0.75),
            y: area.minY + area.height * (dy > 0 ? 0.25 : 0.75)
        )
        let landing = CGPoint(
            x: min(max(anchor.x + dx, area.minX), area.maxX),
            y: min(max(anchor.y + dy, area.minY), area.maxY)
        )
        panMap(mapElement(in: app), from: anchor, to: landing)
    }

    @MainActor
    private func restoreRecordingSheet(in app: XCUIApplication, top: CGFloat, window: CGRect) {
        let grabber = screenshotSheetGrabber(in: app)
        grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: Self.recordingPanPress,
            thenDragTo: coordinate(at: CGPoint(x: window.midX, y: top), on: app.windows.firstMatch),
            withVelocity: .slow,
            thenHoldForDuration: Self.recordingPanPress
        )
        let sheet = element("map-sheet", in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.navigation) { abs(sheet.frame.minY - top) < 8 },
            "the recording sheet should return to its original detent before capture"
        )
    }
}
