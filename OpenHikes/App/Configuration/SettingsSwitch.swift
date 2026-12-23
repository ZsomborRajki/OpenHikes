//
//  SettingsSwitch.swift
//  OpenHikes
//
//  The hiker's switches. The keys that are not switches are ``SettingsKey``'s.
//

import SwiftUI

/// One of the hiker's switches: where it is stored, and what it is until
/// somebody changes it, together so that no reader pairs one switch's key with
/// another's default.
///
/// Each `key` is a storage contract: changing one drops what every hiker
/// chose. `SettingsSwitchTests` spells them out, with each `initial`.
nonisolated struct SettingsSwitch: Sendable {
    let key: String
    let initial: Bool

    /// Whether OpenStreetMap's hiking routes are drawn over the selected map.
    /// Synced, as what the map looks like is the person's choice rather than
    /// the phone's. See ``TileLayer/hikingRoutes``.
    static let hikingRoutes = Self(key: "settings.showsHikingRoutes", initial: true)
    /// Whether Background Trail Tracking is on. Turning it on raises the
    /// system's Always-location prompt.
    static let backgroundTracking = Self(key: "settings.backgroundTrackingEnabled", initial: false)
    /// Whether a photo taken in OpenHikes is also written to the system photo
    /// library. ``PhotoLibraryWriter`` asks for add-only access at save time
    /// rather than when the switch is flipped.
    ///
    /// Off: a second copy costs storage and lands in a library the hiker
    /// curates. The app keeps its own copy either way.
    static let savePhotosToLibrary = Self(key: "settings.savePhotosToLibrary", initial: false)
    /// Whether a hike with no photographs is given Wikimedia Commons' along
    /// its line the first time it is opened. Synced, because the hikes it adds
    /// to are. On, by the owner's decision. See ``HikeCommonsPhotos``.
    static let commonsPhotos = Self(key: "settings.commonsPhotosEnabled", initial: true)
    /// Whether hikes and their photos are mirrored through the user's private
    /// iCloud database. On, because a replaced phone would otherwise open to
    /// an empty list over a switch never found.
    static let cloudSync = Self(key: "settings.cloudSyncEnabled", initial: true)
    /// Whether an active recording or followed trail puts a Live Activity on
    /// the Lock Screen and in the Dynamic Island. The system's own switch for
    /// the app has to say yes too. Read on every update, so turning it off
    /// mid-walk takes the activity down on the next fix.
    static let liveActivities = Self(key: "settings.liveActivitiesEnabled", initial: true)
    /// Whether the app may notice that a paused hike has started moving again,
    /// or that a running one has stopped, and say so. Read on every decision,
    /// so turning it off mid-hike stops the next reminder, and read before a
    /// pause arms anything, so that a pause costs nothing for a hiker who does
    /// not want them.
    static let movementReminders = Self(key: "settings.movementRemindersEnabled", initial: true)
    /// Whether a recording pauses itself at a stop and resumes when the hiker
    /// walks on. Read at every decision, so turning it off mid-hike stops the
    /// next pause, and hands a pause the app has already made to the hiker.
    /// On, by the owner's decision. See ``AutoPauseWatch``.
    static let autoPause = Self(key: "settings.autoPauseEnabled", initial: true)
    /// Whether a walk says which way to go before each junction on its trail,
    /// and the watch taps. Written by the button on the map. See
    /// ``JunctionGuide``.
    ///
    /// Off, by the owner's decision: the warnings speak aloud, and keep the
    /// GPS on through a pocketed walk as a recording does.
    static let junctionWarnings = Self(key: "settings.junctionWarningsEnabled", initial: false)
    /// Whether the screens a live hike is watched from may hold the display
    /// awake. One of the three answers ``ScreenWakePolicy`` asks for.
    ///
    /// Off, because the display is the largest single consumer on the device.
    static let keepScreenAwake = Self(key: "settings.keepScreenAwake", initial: false)
    /// Whether an area's download takes zoom 15 too, with its buildings and
    /// most of its points, for about twice the space: *Extra Detail* under
    /// *Offline Maps*. It changes no area already down, whose row offers the
    /// difference. On, by the owner's decision.
    static let offlineCountriesDetail = Self(key: "settings.offlineCountriesDetail", initial: true)
    /// Whether an area's download takes its heights too, so that a line there
    /// has its elevation profile with no signal: *Elevation Data* under
    /// *Offline Maps*, on *Extra Detail*'s terms.
    ///
    /// In the mountains the heights cost about a tenth of an area's map. Over
    /// ice or a vast area they cost far more, and the row's size says so
    /// before the download.
    static let offlineCountriesElevation = Self(key: "settings.offlineCountriesElevation", initial: true)
    /// Whether the map around the selected hike is kept as it is browsed:
    /// *Auto-Save Tiles* in Settings. Read at every selection. See
    /// ``AutoSaveController``.
    ///
    /// Off, by the owner's decision, and this device's alone: it spends
    /// storage on tiles that stay here. It is for the maps with no download of
    /// their own.
    static let autoSaveTiles = Self(key: "settings.autoSaveTilesEnabled", initial: false)
    /// Whether a finished recording is also written to Health as a hiking
    /// workout. ``HealthKitWorkoutWriter`` asks for authorization at the first
    /// export, rather than when this changes.
    ///
    /// Never synced, because authorization is per device: a synced switch
    /// would raise Health's prompt on a phone where nobody turned it on, and
    /// show on where Health was refused. Off, because Health is the hiker's
    /// most sensitive store.
    static let saveHikesToHealth = Self(key: "settings.savesHikesToHealth", initial: false)
}

nonisolated extension UserDefaults {
    /// What the hiker chose, or the switch's own `initial` where nothing is
    /// stored, which `bool(forKey:)` would read as off.
    func isOn(_ setting: SettingsSwitch) -> Bool {
        object(forKey: setting.key) as? Bool ?? setting.initial
    }
}

extension AppStorage where Value == Bool {
    /// Binds `setting` in the store the view is given (`defaultAppStorage(_:)`).
    init(_ setting: SettingsSwitch) {
        self.init(wrappedValue: setting.initial, setting.key)
    }
}
