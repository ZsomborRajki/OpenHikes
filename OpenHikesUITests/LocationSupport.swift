//
//  LocationSupport.swift
//  OpenHikesUITests
//
//  A launch at a simulated place, and the walk that starts from it. Out of
//  `UITestSupport.swift` for length.
//

import CoreLocation
import XCTest

extension XCTestCase {
    /// Accepts whichever "allow" the location prompt offers. Location prompts
    /// put affirmative choices before the final localized denial action.
    @MainActor
    func addLocationPermissionMonitor() {
        addUIInterruptionMonitor(
            withDescription: "Location permission"
        ) { alert in
            guard alert.buttons.count >= 2 else { return false }
            alert.buttons.element(boundBy: 0).tap()
            return true
        }
    }

    /// Launches with the location prompt not yet answered, the monitor that
    /// grants it in place, and the simulator standing at `coordinate`.
    ///
    /// The position is cleared in a teardown block and not a `defer`: with
    /// `continueAfterFailure` off, a failed assertion skips a test's `defer`s.
    @MainActor
    func launchWithLocation(
        at coordinate: CLLocationCoordinate2D = UITestFixture.trailheadCoordinate,
        arguments: [String] = []
    ) -> XCUIApplication {
        let app = makeApp(arguments: ["--ui-test-enable-location"] + arguments)
        app.resetAuthorizationStatus(for: .location)
        addLocationPermissionMonitor()
        setSimulatedLocation(coordinate)
        addTeardownBlock { @MainActor in XCUIDevice.shared.location = nil }
        return launch(app)
    }

    @MainActor
    func setSimulatedLocation(_ coordinate: CLLocationCoordinate2D) {
        XCUIDevice.shared.location = XCUILocation(
            location: CLLocation(
                coordinate: coordinate,
                altitude: UITestFixture.simulatedAltitude,
                horizontalAccuracy: UITestFixture.simulatedAccuracy,
                verticalAccuracy: UITestFixture.simulatedAccuracy,
                timestamp: .now
            )
        )
    }

    /// Steps the simulator through a trace, waiting for the recorder to accept
    /// each coordinate rather than guessing at a fix interval. A static
    /// simulated location is delivered once, so a fix the recorder turns down
    /// — for implied speed or displacement, see `RecordingFixPolicy` — has to
    /// be handed to it again.
    @MainActor
    func walkRecordedTrace(
        _ trace: [CLLocationCoordinate2D],
        in app: XCUIApplication,
        pace: TimeInterval = UITestFixture.paceSeconds,
        timeout: TimeInterval = UITestTimeout.trace,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let points = element("recording-point-count", in: app)
        XCTAssertTrue(
            points.waitForExistence(timeout: UITestTimeout.existence),
            "the recording's screen never showed its count of points",
            file: file,
            line: line
        )
        for (index, coordinate) in trace.enumerated() {
            if index > 0 {
                Thread.sleep(forTimeInterval: pace)
                setSimulatedLocation(coordinate)
            }
            XCTAssertTrue(
                waitForPointCount(
                    atLeast: index + 1,
                    in: points,
                    pace: pace,
                    timeout: timeout
                ) { self.setSimulatedLocation(coordinate) },
                "the recorder never accepted fix \(index + 1)",
                file: file,
                line: line
            )
        }
    }

    @MainActor
    func waitForPointCount(
        atLeast count: Int,
        in element: XCUIElement,
        pace: TimeInterval = UITestFixture.paceSeconds,
        timeout: TimeInterval = UITestTimeout.trace,
        redeliver: () -> Void
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var nextDelivery = Date().addingTimeInterval(pace)
        while Date() < deadline {
            if let value = element.value as? String,
               let recorded = Int(value), recorded >= count {
                return true
            }
            // How often the count is re-read is not how often a fix is
            // re-delivered. Reading at the pace meant a fix accepted a
            // fraction of a second after it was handed over went unnoticed
            // for a whole pace, and a seventeen-fix walk paid that on every
            // one of them — sixty seconds of a hundred-and-fifty-second test.
            if Date() >= nextDelivery {
                redeliver()
                nextDelivery = Date().addingTimeInterval(pace)
            }
            Thread.sleep(forTimeInterval: UITestTimeout.pollInterval)
        }
        return false
    }
}
