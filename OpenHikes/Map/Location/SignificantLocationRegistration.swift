//
//  SignificantLocationRegistration.swift
//  OpenHikes
//
//  The app's one significant-location-change registration, and the reasons for
//  wanting it.
//
//  `startMonitoringSignificantLocationChanges()` registers the app with the
//  location daemon, not the manager it is called on. So the registration
//  outlives the process and can relaunch it, and one manager's `stop` cancels
//  what another started, measured on a simulator. That is why start and stop
//  are decided here, once. Delivery is not: every manager in the process with a
//  delegate gets each change, so each consumer keeps its own.
//

import CoreLocation
import Foundation

/// Arbitrates the registration between the reasons for wanting it.
final class SignificantLocationRegistration {
    enum Reason: Hashable, CaseIterable, Sendable {
        /// Matching against a followed trail: ``BackgroundTrailTracker``.
        case trailMatching
        /// Noticing that the hiker has walked on from a paused recording:
        /// ``SystemRecordingLocationSource/startMovementWatch()``.
        case pausedRecording
    }

    /// The one manager that start and stop are called on. No consumer can reach
    /// it, and nothing is delivered to it, because it has no delegate.
    private let monitor: any SignificantLocationMonitor

    private var armedReasons: Set<Reason> = []

    /// What this process has told CoreLocation.
    ///
    /// ``unsaid`` differs from both answers, so the first call always goes out,
    /// whichever way it goes: a launch inherits whatever the last one left, and
    /// cannot ask what that was.
    private enum Issued {
        case unsaid
        case armed
        case stoodDown
    }

    private var issued: Issued = .unsaid

    /// - Parameter monitor: `nil` composes a real `CLLocationManager`. A launch
    ///   that must not have one passes a ``DormantLocationSource``.
    init(monitor: (any SignificantLocationMonitor)? = nil) {
        self.monitor = monitor ?? CLLocationManager()
    }

    /// The monitor to hand the consumer that wants delivery for `reason`.
    ///
    /// - Parameter monitor: the consumer's own manager, which carries its
    ///   delegate and answers its authorization questions.
    func client(
        for reason: Reason,
        monitor: (any SignificantLocationMonitor)? = nil
    ) -> Client {
        Client(
            reason: reason,
            registration: self,
            monitor: monitor ?? CLLocationManager()
        )
    }

    /// What the app is registered for. For the suites.
    var armed: Set<Reason> { armedReasons }

    /// States one reason's wish and brings CoreLocation in line with all of
    /// them. Stating a wish again costs nothing.
    private func setArmed(_ isArmed: Bool, for reason: Reason) {
        if isArmed {
            armedReasons.insert(reason)
        } else {
            armedReasons.remove(reason)
        }
        let wanted: Issued = armedReasons.isEmpty ? .stoodDown : .armed
        guard wanted != issued else { return }
        issued = wanted
        switch wanted {
        case .armed: monitor.startSignificantLocationUpdates()
        case .stoodDown: monitor.stopSignificantLocationUpdates()
        case .unsaid: break
        }
    }
}

extension SignificantLocationRegistration {
    /// One reason's view of the shared registration: start and stop state that
    /// reason's wish, and everything else is the consumer's own manager's.
    final class Client: SignificantLocationMonitor {
        private let reason: Reason
        /// Strong, so that the consumers keep the one registration alive. It
        /// holds no reference back.
        private let registration: SignificantLocationRegistration
        private let monitor: any SignificantLocationMonitor

        /// Made only by
        /// ``SignificantLocationRegistration/client(for:monitor:)``.
        init(
            reason: Reason,
            registration: SignificantLocationRegistration,
            monitor: any SignificantLocationMonitor
        ) {
            self.reason = reason
            self.registration = registration
            self.monitor = monitor
        }

        var isAlwaysAuthorized: Bool { monitor.isAlwaysAuthorized }
        var canRequestAlwaysAccess: Bool { monitor.canRequestAlwaysAccess }

        var monitorDelegate: CLLocationManagerDelegate? {
            get { monitor.monitorDelegate }
            set { monitor.monitorDelegate = newValue }
        }

        func requestAlwaysAccess() {
            monitor.requestAlwaysAccess()
        }

        func startSignificantLocationUpdates() {
            registration.setArmed(true, for: reason)
        }

        func stopSignificantLocationUpdates() {
            registration.setArmed(false, for: reason)
        }
    }
}
