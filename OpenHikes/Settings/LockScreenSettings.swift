//
//  LockScreenSettings.swift
//  OpenHikes
//
//  The settings page for what the app shows when it is not open: the Live
//  Activity on the Lock Screen, and the tracking that keeps it and the Home
//  Screen widget current while OpenHikes is closed.
//
//  The two are on one page because the second is only ever for the first and
//  the widget: its footer names both. Left out on a Mac, which has neither —
//  see ``SettingsView``, which decides that.
//

import SwiftUI

struct LockScreenSettings: View {
    let tracker: BackgroundTrailTracker
    /// Only for the authorization it reports — see
    /// ``BackgroundTrackingSection``.
    let locationManager: LocationManager

    @AppStorage(SettingsKey.liveActivitiesEnabled) private var liveActivitiesEnabled =
        SettingsDefault.liveActivitiesEnabled

    static var title: String { String(localized: "Lock Screen & Widget") }

    var body: some View {
        Form {
            liveActivitySection
            BackgroundTrackingSection(tracker: tracker, locationManager: locationManager)
        }
        .navigationTitle(Self.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// The one switch the hiker owns over the Lock Screen banner.
    ///
    /// On by default — see ``SettingsDefault/liveActivitiesEnabled``. The
    /// switch is the app's half of the answer: a hiker who turned Live
    /// Activities off for OpenHikes in the system's own Settings sees nothing
    /// however this reads. The support page says so; the footer says only
    /// what the switch shows.
    ///
    /// Named for the thing, as the system's own switch for it is. It was
    /// *Show on Lock Screen* under a heading that said *Live Activity*; the
    /// page names the place now, so the row names what is shown there.
    private var liveActivitySection: some View {
        Section {
            Toggle("Live Activity", isOn: $liveActivitiesEnabled)
                .accessibilityIdentifier("live-activities-toggle")
        } footer: {
            Text("""
            Shows your distance, time and trail progress on the Lock Screen and in the \
            Dynamic Island while you record or follow a trail.
            """)
        }
    }
}
