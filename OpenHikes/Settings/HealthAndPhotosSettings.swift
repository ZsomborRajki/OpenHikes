//
//  HealthAndPhotosSettings.swift
//  OpenHikes
//
//  The settings page for the two copies the app can keep in somebody else's
//  store: a recorded hike as a workout in Health, and a photo taken on a hike
//  in the photo library.
//
//  They are on one page because they are one decision asked twice. Both are
//  off until the hiker turns them on, neither asks for anything at the flick
//  of its switch, and each footer says that the app keeps its own copy either
//  way.
//
//  On a Mac the page is *Photos* and holds that switch alone: a Mac has no
//  Health (*The Mac* in AGENTS.md), and its camera opens the same picker.
//

import SwiftUI

struct HealthAndPhotosSettings: View {
    @AppStorage(SettingsKey.savesHikesToHealth) private var savesHikesToHealth = SettingsDefault.savesHikesToHealth
    @AppStorage(SettingsKey.savePhotosToLibrary) private var savePhotosToLibrary = SettingsDefault.savePhotosToLibrary

    private static var showsHealth: Bool { !ProcessInfo.processInfo.isiOSAppOnMac }

    static var title: String {
        showsHealth ? String(localized: "Health & Photos") : String(localized: "Photos")
    }

    static var symbolName: String { showsHealth ? "heart" : "photo" }

    var body: some View {
        Form {
            if Self.showsHealth {
                healthSection
            }
            photosSection
        }
        .navigationTitle(Self.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// The one switch that writes into a store belonging to another app.
    ///
    /// Off by default — see ``SettingsDefault/savesHikesToHealth``. Health is
    /// the hiker's most sensitive store and the app has no business writing to
    /// it because they recorded a walk.
    ///
    /// The footer says what goes and what a delete takes back, and nothing
    /// more. What is read — nothing on the phone — is the purpose string's to
    /// say, and the prompt comes at the first write rather than at the flick
    /// of this switch, as it does for *Also Save to Photos*. It promises
    /// nothing about Activity rings: the workout carries no energy, so whether
    /// it moves one is Health's call, not this app's.
    private var healthSection: some View {
        Section {
            Toggle("Save Hikes to Health", isOn: $savesHikesToHealth)
                .accessibilityIdentifier("saves-hikes-to-health-toggle")
        } footer: {
            Text("""
            Saves each hike you record to the Health app as a hiking workout with its route. \
            Deleting the hike also removes the workout.
            """)
        }
    }

    /// The switch behind the photo-library mirror: the add-only access a
    /// camera photo's copy needs, not the read/write access *Find Photos*
    /// asks for on its own (see ``SettingsKey/savePhotosToLibrary``).
    ///
    /// Off by default, and flipping it on asks for nothing: the prompt comes
    /// with the first photo actually saved, where the request is about
    /// something the user is doing rather than something they might do. The
    /// app's own copy is written either way, which is what the footer says —
    /// otherwise "off" reads as "photos aren't kept".
    private var photosSection: some View {
        Section {
            Toggle("Also Save to Photos", isOn: $savePhotosToLibrary)
                .accessibilityIdentifier("save-photos-to-library-toggle")
        } footer: {
            Text("""
            Photos you take on a hike are always kept with the hike. Turn this on to also \
            save a copy to your photo library.
            """)
        }
    }
}
