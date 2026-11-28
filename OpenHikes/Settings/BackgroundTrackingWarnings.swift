//
//  BackgroundTrackingWarnings.swift
//  OpenHikes
//
//  What ``BackgroundTrackingSection`` has to say while its switch is on and
//  the system will not let the feature run as asked, and which of it the way
//  to Settings goes with.
//
//  A value apart from the section because it is a decision, and a decision in
//  a view body is run by no hosted suite. The one it holds is easy to get
//  wrong: *Open Settings* opens the app's own page of the Settings app, and
//  that page grants location access but cannot turn Background App Refresh on
//  once it is off for the whole device. A link under that warning sends a
//  hiker to a switch that is grayed out.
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
    /// does nothing at all.
    let needsAlwaysAccess: Bool
    /// The switch is on and Background App Refresh is not available, which
    /// only decides how promptly the feature does what it does.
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
        // A status this build has no name for is still not *available*,
        // which is all the warning ever claimed.
        @unknown default: refresh = .off
        }
    }

    /// Whether *Open Settings* is offered: with the Always-access warning,
    /// and with that one alone.
    ///
    /// The link opens OpenHikes' own page of the Settings app, which is
    /// where location access is granted. Background App Refresh turned off
    /// for the device is turned on under General, where the link does not
    /// go, and a restriction is not the hiker's to change at all.
    var offersAppSettings: Bool { needsAlwaysAccess }
}
