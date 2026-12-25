//
//  LocationSupport.swift
//  OpenHikesUITests
//
//  A launch at a simulated place, and the walk that starts from it.
//

import CoreLocation
import XCTest

extension XCTestCase {
    /// Accepts whichever "allow" the location prompt offers. The affirmative
    /// choices come before the denial.
    ///
    /// `whileUsing` is for a test that leaves the app and comes back: *Allow
    /// Once* lapses in the background, and the app asks again.
    @MainActor
    func addLocationPermissionMonitor(whileUsing: Bool = false) {
        addUIInterruptionMonitor(
            withDescription: "Location permission"
        ) { alert in
            guard alert.buttons.count >= 2 else { return false }
            let lasting = alert.buttons["Allow While Using App"]
            if whileUsing, lasting.exists {
                lasting.tap()
            } else {
                alert.buttons.element(boundBy: 0).tap()
            }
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
        arguments: [String] = [],
        allowedWhileUsing: Bool = false
    ) -> XCUIApplication {
        let app = makeApp(arguments: ["--ui-test-enable-location"] + arguments)
        app.resetAuthorizationStatus(for: .location)
        addLocationPermissionMonitor(whileUsing: allowedWhileUsing)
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
    /// each coordinate. A static simulated location is delivered once, so a fix
    /// the recorder turns down (`RecordingFixPolicy`) has to be handed to it
    /// again.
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
            // The count is read more often than a fix is delivered again: read
            // only at the pace, a fix accepted a fraction of a second after it
            // was handed over would cost a whole one.
            if Date() >= nextDelivery {
                redeliver()
                nextDelivery = Date().addingTimeInterval(pace)
            }
            Thread.sleep(forTimeInterval: UITestTimeout.pollInterval)
        }
        return false
    }
}
