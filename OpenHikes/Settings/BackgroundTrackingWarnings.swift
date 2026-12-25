//
//  BackgroundTrackingWarnings.swift
//  OpenHikes
//
//  What ``BackgroundTrackingSection`` has to say while its switch is on and
//  the system will not let the feature run as asked. A value apart from the
//  section, because no hosted suite runs a decision in a view body.
//

import UIKit

nonisolated struct BackgroundTrackingWarnings: Equatable, Sendable {
    /// Why Background App Refresh is not there for the app.
    enum Refresh: Equatable, Sendable {
        /// Turned off, for this app or for the whole device. The hiker can
        /// turn it on, under General in the Settings app.
        case off
        /// Not allowed on this device, by a restriction the hiker cannot
        /// lift from there.
        case restricted
    }

    /// The switch is on and Always access is not granted, so the feature
    /// does nothing at all. *Open Settings* is offered with this alone: it
    /// opens the app's own page of the Settings app, which grants location
    /// access and cannot lift what ``refresh`` says.
    let needsAlwaysAccess: Bool
    /// The switch is on and Background App Refresh is not available, which
    /// only decides how promptly the feature works.
    let refresh: Refresh?

    init(isEnabled: Bool, hasAlwaysAccess: Bool, refreshStatus: UIBackgroundRefreshStatus) {
        needsAlwaysAccess = isEnabled && !hasAlwaysAccess
        guard isEnabled else {
            refresh = nil
            return
        }
        switch refreshStatus {
        case .available: refresh = nil
        case .restricted: refresh = .restricted
        case .denied: refresh = .off
        // A status this build has no name for is still not *available*.
        @unknown default: refresh = .off
        }
    }
}
