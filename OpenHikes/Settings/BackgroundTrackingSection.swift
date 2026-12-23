//
//  BackgroundTrackingSection.swift
//  OpenHikes
//
//  The settings section for background trail tracking, on
//  ``LockScreenSettings``: the hiker's switch, and what it says when the
//  system will not let it run.
//
//  **The footer and `NSLocationAlwaysAndWhenInUseUsageDescription` say the
//  same thing on purpose**, and both name both surfaces, because App Review
//  compares the two. See *Platform contracts* in `AGENTS.md`.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// iOS only, because it feeds the widget and the Live Activity while OpenHikes
/// isn't open.
struct BackgroundTrackingSection: View {
    let tracker: BackgroundTrailTracker
    /// Read for the grant, not for a fix. See
    /// ``LocationManager/hasAlwaysAccess``.
    let locationManager: LocationManager

    @AppStorage(.backgroundTracking) private var backgroundTrackingEnabled: Bool
    /// Raised when the switch is turned on and Always access is refused.
    @State private var showAccessDenied = false
    /// Read again when the hiker changes Background App Refresh in the
    /// Settings app.
    @State private var refreshMonitor = BackgroundRefreshMonitor()

    var body: some View {
        #if os(iOS)
        let warnings = BackgroundTrackingWarnings(
            isEnabled: backgroundTrackingEnabled,
            hasAlwaysAccess: locationManager.hasAlwaysAccess,
            refreshStatus: refreshMonitor.status
        )
        Section {
            Toggle("Background Trail Tracking", isOn: binding)
            // Location first: without the grant the feature does nothing,
            // while Background App Refresh only decides how promptly it does
            // it.
            //
            // A row rather than an alert, because no tap need lead here: the
            // grant can be withdrawn in Settings while the switch is on, and
            // the Always prompt is shown once.
            if warnings.needsAlwaysAccess {
                warning("OpenHikes doesn’t have Always location access, so this can’t run.")
                    .accessibilityIdentifier("background-tracking-needs-always")
            }
            // Under the warning it puts right, and under that one alone. See
            // ``BackgroundTrackingWarnings/offersAppSettings``.
            if warnings.offersAppSettings {
                OpenSettingsLink.link
                    .accessibilityIdentifier("background-tracking-open-settings")
            }
            refreshWarning(warnings.refresh)
        } footer: {
            Text(
                """
                Keeps your Home Screen widget and Live Activity showing your \
                progress along the selected trail while OpenHikes is closed.
                """
            )
        }
        // The wording the map's refused location button raises, one case
        // along: see ``LocationAccessNeed``.
        .locationAccessAlert(.always, isPresented: $showAccessDenied)
        #endif
    }

    /// What is said about Background App Refresh, by why it is not there. No
    /// link the app can offer opens its switch, so the sentence says where it
    /// is. Restricted, the hiker cannot change it.
    @ViewBuilder
    private func refreshWarning(_ refresh: BackgroundTrackingWarnings.Refresh?) -> some View {
        switch refresh {
        case .off:
            warning("""
            Background App Refresh is off, so this may not update while OpenHikes is closed. \
            Turn it on in the Settings app, under General.
            """)
            .accessibilityIdentifier("background-tracking-refresh-off")
        case .restricted:
            warning("""
            Background App Refresh isn’t allowed on this device, so this may not update while \
            OpenHikes is closed.
            """)
            .accessibilityIdentifier("background-tracking-refresh-restricted")
        case nil:
            EmptyView()
        }
    }

    /// A key, so that the warnings reach the String Catalog: a `String` is
    /// drawn by `Label`'s verbatim overload. Only the sign is orange, because
    /// orange words on a white row are hard to read.
    private func warning(_ text: LocalizedStringKey) -> some View {
        Label {
            Text(text)
                .font(.subheadline)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }

    /// The switch, which goes back with a reason where Always access is
    /// refused.
    ///
    /// ``BackgroundTrackingOutcome/awaitingPrompt`` leaves it on: the system's
    /// alert is on screen, and a switch that flicked itself off would be
    /// answering for the hiker. If their answer is no, the warning row says
    /// so.
    private var binding: Binding<Bool> {
        Binding(
            get: { backgroundTrackingEnabled },
            set: { newValue in
                backgroundTrackingEnabled = newValue
                guard tracker.setEnabled(newValue) == .needsSettings else { return }
                backgroundTrackingEnabled = false
                showAccessDenied = true
            }
        )
    }
}
