//
//  SettingsView.swift
//  OpenHikes
//
//  The settings sheet reached from the button next to the search bar: a short
//  menu, as the account sheet in Apple Maps is, where every row opens a page
//  of its own, with room for the sentence each switch needs.
//
//  Which map is drawn is chosen on the map: see ``MapModesView``. There is no
//  data-use page, because ``TileNetworkPolicy`` chooses between cellular and
//  Wi-Fi from live conditions.
//

import SwiftData
import SwiftUI

struct SettingsView: View {
    /// Handed on to ``StorageSettings``.
    let autoSave: AutoSaveController
    let backgroundTracker: BackgroundTrailTracker
    /// Only for the authorization it reports: see
    /// ``BackgroundTrackingSection``.
    let locationManager: LocationManager
    /// The community authors this device has blocked.
    let blocks: CommunityBlockList
    let cloudSync: CloudSyncCoordinator
    let proSubscription: ProSubscriptionStore
    let appIcons: AppIconController

    @State private var showProSupport = false

    var body: some View {
        // This body reads nothing that moves. Each row that shows a status is
        // a view of its own, and each page declares the `@AppStorage` behind
        // its own switches, so a write to the defaults never re-runs this menu
        // (*Render isolation, in practice* in `AGENTS.md`).
        NavigationStack {
            Form {
                Section {
                    CloudSyncSettingsRow(sync: cloudSync)
                }
                Section {
                    fieldRows
                    page(
                        HealthAndPhotosSettings.title,
                        systemImage: HealthAndPhotosSettings.symbolName,
                        identifier: "settings-health-photos"
                    ) {
                        HealthAndPhotosSettings()
                    }
                }
                Section {
                    OfflineCountriesSettingsRow()
                    page(StorageSettings.title, systemImage: "internaldrive", identifier: "settings-storage") {
                        StorageSettings(autoSave: autoSave)
                    }
                }
                Section {
                    // Never behind a condition: see ``SettingsProRow``.
                    SettingsProRow(subscription: proSubscription) { showProSupport = true }
                    AppIconSettingsRow(icons: appIcons, subscription: proSubscription) { showProSupport = true }
                    BlockedHikersRow(blocks: blocks)
                }
                aboutSection
            }
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                // Trailing rather than `.confirmationAction`, which would draw
                // the system ✕ in the prominent tint of a Save.
                ToolbarItem(placement: .topBarTrailing) {
                    // A view, because a `.toolbar` closure is inlined into the
                    // body around it: see ``DismissButton``.
                    DismissButton()
                        .accessibilityIdentifier("settings-close")
                }
            }
            .sheet(isPresented: $showProSupport) {
                ProSupportView(store: proSubscription)
            }
        }
        .accessibilityIdentifier("settings-screen")
    }

    private var aboutSection: some View {
        Section {
            page(AboutSettings.title, systemImage: "info.circle", identifier: "settings-about") {
                AboutSettings()
            }
        }
    }

    /// The pages about this device being out on a trail, left out on a Mac,
    /// which runs the iPad app (*The Mac* in AGENTS.md) and has no use for a
    /// recording's pauses, reminders and screen, or for a Lock Screen kept
    /// current in a pocket. A switch left out keeps its stored value or its
    /// default.
    @ViewBuilder private var fieldRows: some View {
        if !ProcessInfo.processInfo.isiOSAppOnMac {
            page(HikingSettings.title, systemImage: "figure.hiking", identifier: "settings-hiking") {
                HikingSettings()
            }
            page(LockScreenSettings.title, systemImage: "widget.small", identifier: "settings-lock-screen") {
                LockScreenSettings(tracker: backgroundTracker, locationManager: locationManager)
            }
        }
    }

    /// A row that pushes `destination`, named as the page names itself.
    private func page<Destination: View>(
        _ title: String,
        systemImage: String,
        identifier: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink(destination: destination) {
            Label(title, systemImage: systemImage)
        }
        .accessibilityIdentifier(identifier)
    }
}

#Preview {
    let container: ModelContainer
    do {
        container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
    } catch {
        preconditionFailure("Failed to create preview container: \(error)")
    }
    let subscription = ProSubscriptionStore(currentEntitlements: { false })
    return SettingsView(
        autoSave: AutoSaveController(),
        backgroundTracker: BackgroundTrailTracker(container: container),
        locationManager: LocationManager(),
        blocks: CommunityBlockList(),
        cloudSync: CloudSyncCoordinator(defaults: .standard, isSyncingThisLaunch: false),
        proSubscription: subscription,
        appIcons: AppIconController(subscription: subscription)
    )
}
