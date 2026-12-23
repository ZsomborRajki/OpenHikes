//
//  DormantLocationSource.swift
//  OpenHikes
//
//  The location stack a launch gets when it must not have one.
//

import CoreLocation
import Foundation

/// A `CLLocationManager` stand-in that reports no access and starts nothing,
/// for a launch without ``AppLaunchEnvironment/usesLiveLocation``: every hosted
/// unit test, and every UI test that did not ask for the live feed.
///
/// Leaving `start()` uncalled is not enough: ``BackgroundTrailTracker`` arms
/// monitoring from its own `init` and from an authorization callback, by a
/// stored setting that belongs to whoever last used the simulator.
///
/// It answers `.denied`, because `.notDetermined` has
/// ``LocationManager/start()`` put a system alert on screen. Both delegates are
/// weak, because their owners hold this object.
final class DormantLocationSource: ForegroundLocationSource, SignificantLocationMonitor {
    var foregroundAuthorizationStatus: CLAuthorizationStatus { .denied }
    var isAlwaysAuthorized: Bool { false }
    var canRequestAlwaysAccess: Bool { false }

    weak var foregroundDelegate: CLLocationManagerDelegate?
    weak var monitorDelegate: CLLocationManagerDelegate?

    /// Stored so that a caller reads back what it set.
    var desiredAccuracy: CLLocationAccuracy = kCLLocationAccuracyBest
    var distanceFilter: CLLocationDistance = kCLDistanceFilterNone

    func requestWhenInUseAuthorization() { /* intentionally dormant */ }
    func startUpdatingLocation() { /* intentionally dormant */ }
    func stopUpdatingLocation() { /* nothing was ever started */ }
    func requestAlwaysAccess() { /* intentionally dormant */ }
    func startSignificantLocationUpdates() { /* intentionally dormant */ }
    func stopSignificantLocationUpdates() { /* nothing was ever started */ }
}

/// A ``TrailRegionMonitor`` that registers nothing, on the same launches and
/// for the same reason: the tracker opens its region monitor from its own
/// `init` too.
nonisolated struct DormantTrailRegionMonitor: TrailRegionMonitor {
    func setRegion(_ region: TrailRegion?) { /* intentionally dormant */ }
    func currentState() -> TrailRegionState { .unknown }
    func startObserving(_ onChange: @MainActor @Sendable (TrailRegionState) -> Void) {
        // Never called back: there is no condition to cross.
    }
}
