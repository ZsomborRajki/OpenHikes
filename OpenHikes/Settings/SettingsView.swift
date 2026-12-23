//
//  SettingsView.swift
//  OpenHikes
//
//  The settings sheet reached from the button next to the search bar: a
//  short menu, as the account sheet in Apple Maps is, where every row opens a
//  page of its own.
//
//  It was one `Form` of eleven sections, each a heading, a switch and a
//  footer, about three screens long. A switch that needs a sentence to
//  explain it needs room for the sentence, so each one is on a page with its
//  footer under it, and what is left here fits one screen and names where
//  things are: iCloud with its status, the three pages of switches, the two
//  about what is kept on the device, the subscription, the app's icon, the
//  blocks and About.
//
//  Which map is drawn, and whether the hiking routes are drawn over it, is
//  chosen on the map — see ``MapModesView``.
//
//  There is deliberately no data-use page. The app is meant to be walked
//  with rather than configured, so the choice between cellular and Wi-Fi is
//  made automatically by ``TileNetworkPolicy`` from conditions the system
//  already publishes — see its notes for why that is both cheaper and less
//  wrong than a switch the hiker has to set before setting off.
//

import SwiftData
import SwiftUI

struct SettingsView: View {
    /// Handed on to ``StorageSettings``, which measures and deletes by the
    /// manifests auto-save writes, and to its switch.
    let autoSave: AutoSaveController
    let backgroundTracker: BackgroundTrailTracker
    /// Only for the authorization it reports — see
    /// ``BackgroundTrackingSection``.
    let locationManager: LocationManager
    /// The community authors this device has blocked. Drawn by
    /// ``BlockedHikersRow``, which is absent while the list is empty.
    let blocks: CommunityBlockList
    let cloudSync: CloudSyncCoordinator
    let proSubscription: ProSubscriptionStore
    let appIcons: AppIconController

    @State private var showProSupport = false

    var body: some View {
        // This body reads nothing that moves: no stored setting, no status,
        // no subscription and no hike. Each row that shows one is a view of
        // its own (the iCloud status, the bytes the countries take, the
        // subscription, the icon, the count of blocks), and each page declares
        // the `@AppStorage` behind its own switches, so a write to the defaults
        // re-runs the page that is up and never this menu (*Render isolation,
        // in practice* in `AGENTS.md`).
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
                    // A view rather than `Button(role: .close) { dismiss() }`:
                    // a `.toolbar` closure is inlined into the body around it.
                    // See ``DismissButton`` for what the environment's dismiss
                    // action costs a screen that declares it.
                    DismissButton()
                        .accessibilityIdentifier("settings-close")
                }
            }
            // Presented from inside this sheet, which is itself presented from
            // inside `MapSheet` — the repository's rule about where a modal
            // has to live applies at every level.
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

    /// The pages about this device being out on a trail, left out on a Mac.
    ///
    /// An Apple silicon Mac runs this as the iPad app (*The Mac* in
    /// AGENTS.md), and nobody carries a Mac on a hike. Each switch on these
    /// two pages is about the device that is carried: a recording's pauses,
    /// reminders and screen, and the Lock Screen and widget kept current in
    /// a pocket. A Mac has no Lock Screen or Live Activity, so there they
    /// would be switches that do nothing. ``HealthAndPhotosSettings`` leaves
    /// its Health switch out for the same reason. What stays is what a Mac
    /// does use: iCloud, the photos switch (a Mac's camera opens the same
    /// picker), offline maps and storage, the subscription, blocks and
    /// About. A switch left out keeps its stored value or its default.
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
    ///
    /// The title is a `String` the page worded with `String(localized:)`, so
    /// the row and the bar over the page it opens cannot come to disagree.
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
