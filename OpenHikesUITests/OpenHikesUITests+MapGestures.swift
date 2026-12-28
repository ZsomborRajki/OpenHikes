//
//  OpenHikesUITests+MapGestures.swift
//  OpenHikesUITests
//
//  Run the performance tests by name on an iPhone for hitches and CPU,
//  or through Scripts/render-trace.sh for the bodies each gesture wakes.
//

import XCTest

extension OpenHikesUITests {
    @MainActor
    func testFocusingSearchRaisesTheSheetAndLoweringItEndsTheSearch() {
        let app = launchApp(arguments: ["--ui-test-seed-hikes=1"])
        expectSheet(at: .compact, in: app)
        let search = element("map-search", in: app)
        search.tap()
        expectSheet(at: .full, in: app)
        search.typeText("Seeded")
        let results = app.staticTexts["Your Hikes"]
        XCTAssertTrue(results.waitForExistence(timeout: UITestTimeout.navigation))

        dragSheet(to: .middle, in: app)
        XCTAssertTrue(results.waitForNonExistence(timeout: UITestTimeout.navigation))
        awaitHikeRow(titled: "Seeded Trail 1", in: app)
        search.tap()
        expectSheet(at: .full, in: app)
        XCTAssertTrue(results.waitForExistence(timeout: UITestTimeout.navigation))
    }

    // MARK: - Measurements

    // Resolve the coordinates first and stop before checking the gesture or
    // putting the map back. A query can cost more CPU than the gesture itself.

    @MainActor
    private func mapShowingPlaces() -> XCUIApplication {
        let app = startUpright {
            launchApp(arguments: ["--ui-test-import-gpx=\(PlaceFixture.gpxName)"])
        }
        openHikeDetail(in: app, titled: PlaceFixture.hikeTitle)
        let pin = element("hike-place", in: app)
        XCTAssertTrue(pin.waitForExistence(timeout: UITestTimeout.navigation))
        return app
    }

    @MainActor
    func testMapZoomPerformance() {
        let app = mapShowingPlaces()
        dragSheet(to: .compact, in: app)
        let map = element("trail-map", in: app)
        let initial = pinDistance(in: app)
        measureMap(in: app) {
            // Bring the pins near the pinch center so both stay on screen.
            pan(
                from: app.coordinate(withNormalizedOffset: Self.recenterStart),
                to: app.coordinate(withNormalizedOffset: Self.recenterEnd)
            )
            let before = pinDistance(in: app)
            startMeasuring()
            map.pinch(withScale: 2, velocity: Self.pinchVelocity)
            stopMeasuring()
            let after = pinDistance(in: app)
            XCTAssertGreaterThan(after, before * Self.minimumZoom)

            dragSheet(to: .middle, in: app)
            let zoom = app.buttons["Zoom"]
            XCTAssertTrue(scrollIntoView(zoom, in: app))
            zoom.tap()
            expectSheet(at: .middle, in: app)
            dragSheet(to: .compact, in: app)
            let restored = pinDistance(in: app)
            XCTAssertLessThan(restored, after * Self.maximumReset)
            XCTAssertEqual(restored, initial, accuracy: initial * Self.resetTolerance)
        }
    }

    /// A pinch can land on the sheet. Two pins moving apart proves the
    /// scale changed even if the center moved as well.
    @MainActor
    private func pinDistance(in app: XCUIApplication) -> CGFloat {
        let places = app.descendants(matching: .any).matching(identifier: "hike-place")
        guard places.count == 2 else {
            XCTFail("The zoom check needs both places on the map.")
            return 0
        }
        let first = places.element(boundBy: 0).frame
        let last = places.element(boundBy: 1).frame
        return hypot(first.midX - last.midX, first.midY - last.midY)
    }

    @MainActor
    func testMapPanPerformance() {
        let app = mapShowingPlaces()
        let pin = element("hike-place", in: app)
        let map = element("trail-map", in: app).frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let y = map.minY + map.height * Self.panHeight
        let dx = map.width * Self.halfPan
        let start = origin.withOffset(CGVector(dx: map.midX + dx, dy: y))
        let end = origin.withOffset(CGVector(dx: map.midX - dx, dy: y))
        measureMap(in: app) {
            let original = pin.frame.midX
            startMeasuring()
            pan(from: start, to: end)
            stopMeasuring()
            XCTAssertTrue(waitUntil { pin.exists && pin.frame.midX < original - Self.minimumPan })
            pan(from: end, to: start)
            XCTAssertTrue(waitUntil { pin.exists && pin.frame.midX > original - Self.minimumPan })
        }
    }

    @MainActor
    func testMapSheetDragPerformance() {
        let app = startUpright { launchApp(arguments: ["--ui-test-seed-hikes=12"]) }
        expectSheet(at: .compact, in: app)
        let handle = app.buttons["Sheet Grabber"]
        XCTAssertTrue(handle.waitForExistence(timeout: UITestTimeout.navigation))
        let frame = handle.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: frame.midX, dy: frame.midY))
        measureMap(in: app) {
            startMeasuring()
            pullSheet(from: start, to: .full, in: app)
            stopMeasuring()
            expectSheet(at: .full, in: app)
            // Check the fixture starting with XCTest’s discarded warm-up.
            // An empty sheet can reach the same detent.
            awaitHikeRow(titled: "Seeded Trail 1", in: app)
            dragSheet(to: .compact, in: app)
        }
    }

    @MainActor
    private func measureMap(in app: XCUIApplication, action: () -> Void) {
        let options = XCTMeasureOptions()
        options.iterationCount = Self.mapIterations
        options.invocationOptions = [.manuallyStart, .manuallyStop]
        var metrics: [any XCTMetric] = [XCTCPUMetric(application: app)]
        if #available(iOS 26, *) {
            metrics.append(XCTHitchMetric(application: app))
        }
        reportConditions("before")
        measure(metrics: metrics, options: options, block: action)
        reportConditions("after")
    }

    /// Two runs on the same phone can have very different frame budgets
    /// after a few minutes of gestures. Keep the conditions with the results.
    private func reportConditions(_ when: String) {
        let process = ProcessInfo.processInfo
        let heat = switch process.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
        print("Map gesture \(when) thermal=\(heat) lowPower=\(process.isLowPowerModeEnabled)")
    }

    /// Lift after stopping, so momentum cannot carry the pin out of the map.
    @MainActor
    private func pan(from start: XCUICoordinate, to end: XCUICoordinate) {
        start.press(
            forDuration: Self.panPress,
            thenDragTo: end,
            withVelocity: .slow,
            thenHoldForDuration: Self.panPress
        )
    }

    private static let mapIterations = 5
    private static let panHeight: CGFloat = 0.2
    private static let halfPan: CGFloat = 0.2
    private static let panPress: TimeInterval = 0.1
    private static let minimumPan: CGFloat = 50
    private static let recenterStart = CGVector(dx: 0.5, dy: 0.25)
    private static let recenterEnd = CGVector(dx: 0.25, dy: 0.5)
    private static let pinchVelocity: CGFloat = 1.5
    private static let minimumZoom: CGFloat = 1.4
    private static let maximumReset: CGFloat = 0.75
    private static let resetTolerance: CGFloat = 0.20
}
