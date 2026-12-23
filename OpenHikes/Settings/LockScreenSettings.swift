//
//  LockScreenSettings.swift
//  OpenHikes
//
//  The settings page for what the app shows when it is not open: the Live
//  Activity on the Lock Screen, and the tracking that keeps it and the Home
//  Screen widget current. ``SettingsView`` leaves it out on a Mac.
//

import SwiftUI

struct LockScreenSettings: View {
    let tracker: BackgroundTrailTracker
    /// Only for the authorization it reports: see
    /// ``BackgroundTrackingSection``.
    let locationManager: LocationManager

    @AppStorage(.liveActivities) private var liveActivitiesEnabled: Bool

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

    /// The app's half of the answer: a hiker who turned Live Activities off
    /// for OpenHikes in the system's own Settings sees nothing however this
    /// reads. The support page says so.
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
