//
//  BackgroundTrackingTests.swift
//  OpenHikesTests
//
//  The background relaunch: the app is woken by a significant location change
//  with nothing in memory. What it then does rests on whether Always is
//  granted, which hike `UserDefaults` says was selected, and the fix the
//  delegate is handed.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import SwiftData
import Testing

/// Stands in for the app's second `CLLocationManager`, the significant-change
/// one.
final class StubLocationMonitor: SignificantLocationMonitor {
    enum Authorization {
        case notDetermined, whenInUse, always, denied
    }

    var authorization: Authorization = .notDetermined
    private(set) var isMonitoring = false
    private(set) var alwaysAccessRequests = 0
    private(set) var startCount = 0
    private(set) var stopCount = 0
    weak var monitorDelegateObject: AnyObject?

    var isAlwaysAuthorized: Bool { authorization == .always }

    var canRequestAlwaysAccess: Bool {
        authorization == .notDetermined || authorization == .whenInUse
    }

    var monitorDelegate: CLLocationManagerDelegate? {
        get { monitorDelegateObject as? CLLocationManagerDelegate }
        set { monitorDelegateObject = newValue }
    }

    func requestAlwaysAccess() { alwaysAccessRequests += 1 }

    func startSignificantLocationUpdates() {
        isMonitoring = true
        startCount += 1
    }

    func stopSignificantLocationUpdates() {
        isMonitoring = false
        stopCount += 1
    }

    /// Delivers a fix as CoreLocation does, through the delegate the tracker
    /// registered.
    ///
    /// `onMainActor` runs its body synchronously for a caller on the main
    /// actor, so whether the fix is accepted, and for which hike, is settled
    /// when this returns. Matching it and writing the App Group snapshot are
    /// off the main actor: a test asserting on the store waits through
    /// ``BackgroundDeliveryTests/deliver(_:)``.
    func deliver(_ location: CLLocation) {
        monitorDelegate?.locationManager?(CLLocationManager(), didUpdateLocations: [location])
    }

    /// The user answering the Always prompt, long after it was shown.
    func grantAlways() {
        authorization = .always
        monitorDelegate?.locationManagerDidChangeAuthorization?(CLLocationManager())
    }

    /// CoreLocation reports the authorization the app already has once, on its
    /// own, right after the manager is created. So every launch syncs the
    /// region twice.
    func reportAuthorizationUnchanged() {
        monitorDelegate?.locationManagerDidChangeAuthorization?(CLLocationManager())
    }
}

/// Which CoreLocation calls the tracker makes, and when. None of these
/// publish, so they need no App Group.
@Suite("Background tracking authorization")
final class BackgroundTrackingAuthorizationTests {
    private let container: ModelContainer
    private let defaults: UserDefaults
    private let monitor = StubLocationMonitor()
    // periphery:ignore - assigned and never read on purpose; it is the strong
    // reference that keeps the tracker alive.
    /// Held for the length of the test: the monitor holds its delegate weakly,
    /// as CoreLocation does.
    private var retainedTracker: BackgroundTrailTracker?

    init() throws {
        container = try Fixture.modelContainer()
        defaults = Scratch.defaults()
    }

    @discardableResult private func makeTracker() -> BackgroundTrailTracker {
        let newTracker = BackgroundTrailTracker(container: container, monitor: monitor, defaults: defaults)
        retainedTracker = newTracker
        return newTracker
    }

    /// Records a selection as a previous launch would have left one.
    /// Monitoring is armed only with a trail to match against, and the id is
    /// enough for that: it never has to name a hike that exists.
    private func seedSelection() {
        defaults.set(UUID().uuidString, forKey: SettingsKey.lastSelectedHikeID)
    }

    @Test("turning tracking on with Always already granted starts monitoring")
    func enablingWhenAuthorizedStarts() {
        monitor.authorization = .always
        seedSelection()
        let tracker = makeTracker()

        tracker.setEnabled(true)

        #expect(monitor.isMonitoring)
        #expect(monitor.alwaysAccessRequests == 0, "there is nothing left to ask for")
    }

    @Test("turning tracking on without Always asks for it rather than starting")
    func enablingWithoutAlwaysAsks() {
        for authorization in [StubLocationMonitor.Authorization.notDetermined, .whenInUse] {
            let localMonitor = StubLocationMonitor()
            localMonitor.authorization = authorization
            let localTracker = BackgroundTrailTracker(container: container, monitor: localMonitor, defaults: defaults)
            retainedTracker = localTracker

            localTracker.setEnabled(true)

            // Nothing is selected here and the prompt still goes up: answering
            // it is a trip out of the app that should not be repeated for each
            // trail.
            #expect(localMonitor.alwaysAccessRequests == 1, "\(authorization)")
            #expect(!localMonitor.isMonitoring, "monitoring without Always would never deliver anything")
        }
    }

    /// Asking again cannot change a refusal. Only Settings can.
    @Test("a refused app asks for nothing and starts nothing")
    func deniedAuthorizationDoesNothing() {
        monitor.authorization = .denied
        let tracker = makeTracker()

        tracker.setEnabled(true)

        #expect(monitor.alwaysAccessRequests == 0)
        #expect(!monitor.isMonitoring)
    }

    @Test("turning tracking off stops monitoring")
    func disablingStops() {
        monitor.authorization = .always
        seedSelection()
        let tracker = makeTracker()
        tracker.setEnabled(true)
        // Not zero: the launch found the toggle off and stood monitoring down,
        // which cancels a registration left by a previous launch.
        let stopsBeforeDisabling = monitor.stopCount

        tracker.setEnabled(false)

        #expect(!monitor.isMonitoring)
        #expect(monitor.stopCount == stopsBeforeDisabling + 1)
    }

    @Test("granting Always afterwards arms monitoring")
    func grantingAlwaysLaterStarts() {
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        seedSelection()
        let tracker = makeTracker()
        tracker.setEnabled(true)
        #expect(!monitor.isMonitoring, "precondition: the prompt is still open")

        monitor.grantAlways()

        #expect(monitor.isMonitoring)
    }

    @Test("granting Always with the feature off starts nothing")
    func grantingAlwaysWhileDisabledStartsNothing() {
        defaults.set(false, forKey: SettingsSwitch.backgroundTracking.key)
        makeTracker()

        monitor.grantAlways()

        #expect(!monitor.isMonitoring)
    }

    /// The system wakes the app *so that* it can register again and receive
    /// the pending event. An app that does not stops updating, silently, for
    /// good.
    @Test("a launch with tracking on and Always granted re-arms monitoring")
    func launchReArmsMonitoring() {
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        monitor.authorization = .always
        seedSelection()

        makeTracker()

        #expect(monitor.isMonitoring, "the wake-up is wasted otherwise")
    }

    @Test("a launch with tracking off re-arms nothing")
    func launchWithoutTrackingDoesNotArm() {
        monitor.authorization = .always
        seedSelection()
        makeTracker()
        #expect(!monitor.isMonitoring)
    }

    /// Armed with nothing selected, every significant change relaunches the
    /// app for nothing: hundreds of wakes over a long drive, and then iOS's
    /// background-location reminder.
    @Test("a launch with tracking on but nothing selected arms nothing")
    func launchWithoutSelectionDoesNotArm() {
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        monitor.authorization = .always

        makeTracker()

        #expect(monitor.startCount == 0, "there is no trail to match a fix against")
    }

    @Test("granting Always with nothing selected starts nothing")
    func grantingAlwaysWithoutSelectionStartsNothing() {
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        makeTracker()

        monitor.grantAlways()

        #expect(monitor.startCount == 0)
    }
}
