//
//  JunctionLocationFeed.swift
//  OpenHikes
//
//  The fixes junction warnings are given while a walk follows its trail, with
//  the phone in a pocket as much as in a hand.
//
//  A feed of its own, because a warning has to come a hundred and fifty
//  meters before a fork: the hike screen's follow loop stops when the screen
//  does, and significant-location changes arrive every five hundred meters or
//  so. It asks for what a recording asks for (``RecordingEnergyPolicy``),
//  with background delivery, and only while the warnings are on and a walk is
//  following. *Energy policies in force* in `AGENTS.md` has the cost.
//

import CoreLocation
import Foundation

nonisolated struct JunctionFix: Sendable {
    let coordinate: CLLocationCoordinate2D
    /// When the receiver's is worth reading: see
    /// ``LocationFixPolicy/course(of:)``.
    let course: CLLocationDirection?
}

/// A test seam.
@MainActor
protocol JunctionLocationFeeding: AnyObject {
    /// Delivers accepted fixes on the main actor, in the order they were taken.
    func start(deliver: @escaping @MainActor (JunctionFix) -> Void)
    func stop()
}

/// For a hosted suite or a UI test, where a background session would outlive
/// the test.
@MainActor
final class DormantJunctionLocationFeed: JunctionLocationFeeding {
    func start(deliver _: @MainActor (JunctionFix) -> Void) { /* nothing to deliver */ }
    func stop() { /* nothing running */ }
}

#if os(iOS)
@MainActor
final class SystemJunctionLocationFeed: NSObject, JunctionLocationFeeding {
    /// Wider than a recording accepts: a warning needs to know which trail the
    /// hiker is on, not where on it to the meter.
    nonisolated static let maximumHorizontalAccuracy: CLLocationAccuracy = 50

    private let manager = CLLocationManager()
    private var deliver: (@MainActor (JunctionFix) -> Void)?
    /// What `manager` was last given, so that an unchanged answer makes no
    /// call into Core Location.
    private var appliedProfile: RecordingEnergyProfile?
    /// Keeps a When In Use authorization applying once the screen locks, as the
    /// recorder's does: see `HikeRecorder+State.swift`.
    private var backgroundSession: CLBackgroundActivitySession?

    override init() {
        super.init()
        manager.delegate = self
    }

    func start(deliver: @escaping @MainActor (JunctionFix) -> Void) {
        self.deliver = deliver
        manager.activityType = .fitness
        updateEnergyProfile()
        // An automatic pause does not resume by itself, and a hiker who stopped
        // for a view would walk on unwarned.
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        if backgroundSession == nil { backgroundSession = CLBackgroundActivitySession() }
        manager.startUpdatingLocation()
    }

    func stop() {
        deliver = nil
        manager.stopUpdatingLocation()
        appliedProfile = nil
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
        backgroundSession?.invalidate()
        backgroundSession = nil
    }

    private func receive(_ fixes: [JunctionFix]) {
        guard let deliver else { return }
        // Before the fixes, because one of them can stop the feed.
        updateEnergyProfile()
        for fix in fixes { deliver(fix) }
    }

    /// Asked at every batch of fixes and not observed, so a change that comes
    /// while the hiker stands still takes effect once they walk on.
    private func updateEnergyProfile() {
        guard let profile = Self.profileToApply(over: appliedProfile, power: .reported()) else { return }
        appliedProfile = profile
        manager.desiredAccuracy = profile.desiredAccuracy
        manager.distanceFilter = profile.distanceFilter
    }

    /// `nil` where `applied` already asks the GPS for what `power` calls for.
    /// Its `reason` is the recording screen's, and no difference here.
    nonisolated static func profileToApply(
        over applied: RecordingEnergyProfile?,
        power: PowerState
    ) -> RecordingEnergyProfile? {
        let profile = RecordingEnergyPolicy.profile(for: RecordingEnergyPolicy.Conditions(
            isLowPowerModeEnabled: power.isLowPowerModeEnabled,
            thermalState: power.thermalState
        ))
        guard profile.desiredAccuracy != applied?.desiredAccuracy
            || profile.distanceFilter != applied?.distanceFilter
        else { return nil }
        return profile
    }
}

extension SystemJunctionLocationFeed: CLLocationManagerDelegate {
    nonisolated func locationManager(_: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fixes = locations
            .filter { location in
                LocationFixPolicy.accepts(
                    location,
                    maximumAge: LocationFixPolicy.foregroundMaximumAge,
                    maximumHorizontalAccuracy: Self.maximumHorizontalAccuracy
                )
            }
            .map { JunctionFix(coordinate: $0.coordinate, course: LocationFixPolicy.course(of: $0)) }
        // An empty batch too, or a feed whose fixes are all too coarse would
        // never be given the accuracy back.
        onMainActor { [weak self] in self?.receive(fixes) }
    }

    nonisolated func locationManager(_: CLLocationManager, didFailWithError _: any Error) {
        // A failed fix is a missed warning, never a reason to stop.
    }
}
#endif
