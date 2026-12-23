//
//  HealthAndPhotosSettings.swift
//  OpenHikes
//
//  The settings page for the two copies the app can keep in somebody else's
//  store, a recorded hike in Health and a photo in the photo library, and for
//  the photographs from Wikimedia Commons it can add to a hike that has none.
//
//  On a Mac the page is *Photos* and holds the photo switches alone, because a
//  Mac has no Health (*The Mac* in AGENTS.md).
//

import SwiftUI

struct HealthAndPhotosSettings: View {
    @AppStorage(.saveHikesToHealth) private var savesHikesToHealth: Bool
    @AppStorage(.savePhotosToLibrary) private var savePhotosToLibrary: Bool
    @AppStorage(.commonsPhotos) private var addsCommonsPhotos: Bool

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
            commonsSection
        }
        .navigationTitle(Self.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// The one switch that writes into a store belonging to another app: see
    /// ``SettingsSwitch/saveHikesToHealth``.
    ///
    /// The footer says what goes and what a delete takes back. It promises
    /// nothing about Activity rings: the workout carries no energy, so whether
    /// it moves one is Health's call.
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

    /// The switch behind the photo-library mirror: see
    /// ``SettingsSwitch/savePhotosToLibrary``. The footer says that the app
    /// keeps its own copy either way, or "off" would read as "photos aren't
    /// kept".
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

    /// The switch behind ``HikeCommonsPhotos``: see
    /// ``SettingsSwitch/commonsPhotos``. That the line goes to Wikimedia is
    /// the privacy policy's to say.
    private var commonsSection: some View {
        Section {
            Toggle("Add Photos from Wikimedia Commons", isOn: $addsCommonsPhotos)
                .accessibilityIdentifier("commons-photos-toggle")
        } footer: {
            Text("""
            The first time you open a hike with no photos, OpenHikes adds openly licensed photos \
            taken along its route.
            """)
        }
    }
}
