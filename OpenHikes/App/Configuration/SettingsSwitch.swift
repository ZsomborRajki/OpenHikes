//
//  SettingsSwitch.swift
//  OpenHikes
//
//  The hiker's switches: where each is stored, with what it is until somebody
//  changes it, so a reader cannot pair one switch's key with another's
//  default. The keys that are not switches are ``SettingsKey``'s.
//

import SwiftUI

/// One of the hiker's switches: where it is stored, and what it is until
/// somebody changes it.
///
/// Each `key` is a storage contract: changing one drops what every hiker chose.
/// `SettingsSwitchTests` spells them out, with each `initial`.
nonisolated struct SettingsSwitch: Sendable {
    let key: String
    let initial: Bool

    /// Whether OpenStreetMap's hiking routes are drawn over the selected
    /// map — see ``TileLayer/hikingRoutes``. Synced through
    /// ``SyncedSettingsMirror`` beside ``SettingsKey/tileProviderID``: it is
    /// a choice of what the map looks like, which is the person's rather than
    /// the phone's.
    ///
    /// On. The marked routes are what a hiking map is read for, and the app
    /// draws them itself from squares it keeps once they have been seen, so
    /// the layer costs a new area a few hundred kilobytes and nobody's server
    /// a request. It was off while it was Waymarked Trails' tiles: a second
    /// request for every one the map made, to a server a volunteer runs. A
    /// hiker who switched it off keeps it off: a stored answer outranks this.
    static let hikingRoutes = Self(key: "settings.showsHikingRoutes", initial: true)
    /// Whether Background Trail Tracking is on, read by `BackgroundTrailTracker`
    /// at launch to decide whether to re-arm significant-change monitoring.
    ///
    /// Off. Turning it on is what raises the system's Always-location prompt.
    static let backgroundTracking = Self(key: "settings.backgroundTrackingEnabled", initial: false)
    /// Whether a photo taken in OpenHikes is also written to the system photo
    /// library. ``PhotoLibraryWriter`` asks for add-only access at save time
    /// rather than when the switch is flipped.
    ///
    /// The system `PhotosPicker` needs no photo-library permission. *Find
    /// Photos* independently requests read/write access through
    /// ``PhotosLibraryReader/requestAccess()`` when the hiker asks to scan.
    ///
    /// Off. A second copy in the user's photo library is a reasonable thing to
    /// want and an unreasonable thing to assume: it costs storage, it mixes
    /// trail pictures into a library the user curates themselves, and it needs
    /// the add-only access described above. The app's own copy is the one the
    /// hike depends on either way.
    static let savePhotosToLibrary = Self(key: "settings.savePhotosToLibrary", initial: false)
    /// Whether a hike with no photographs is given Wikimedia Commons'
    /// along its line the first time it is opened — see
    /// ``HikeCommonsPhotos``. Read by the hike's photo section through
    /// ``StoredSettings``, which withdraws a question already out when it is
    /// turned off, and synced, because the hikes it adds to are.
    ///
    /// On, by the owner's decision (#1955). A hike with nothing on its strip
    /// gains openly licensed pictures of the ground it crosses, each credited
    /// and deletable. A hiker who would rather not send a hike's line to
    /// Wikimedia, or keep strangers' pictures on their walks, turns it off.
    static let commonsPhotos = Self(key: "settings.commonsPhotosEnabled", initial: true)
    /// Whether hikes and their photos are mirrored through the user's private
    /// iCloud database. Read by ``CloudSyncCoordinator`` at launch, and the
    /// only one of the three reasons sync might be idle that the app decides
    /// for itself — the other two are the Apple Account and the test guard.
    ///
    /// On. Unlike the photo-library switch this costs the user nothing they
    /// did not already have — it is their own private iCloud storage, holding
    /// data they created, readable by nobody else — and the failure it
    /// prevents is the one people notice: a replaced phone that opens to an
    /// empty hikes list because a switch was never found.
    static let cloudSync = Self(key: "settings.cloudSyncEnabled", initial: true)
    /// Whether an active recording or followed trail puts a Live Activity on
    /// the Lock Screen and in the Dynamic Island. Read by
    /// ``HikeLiveActivityController`` on every update rather than captured, so
    /// turning it off mid-walk takes the activity down on the next fix.
    ///
    /// This is the app's half of the answer; the system's per-app Live
    /// Activities switch is the other half, and both have to say yes.
    ///
    /// On. The walk is already happening and the phone is already awake for
    /// it — the location background mode runs for the whole hike — so the
    /// activity costs a redraw every twenty seconds rather than any new
    /// wakeups, and it is the difference between glancing at a Lock Screen and
    /// unlocking a phone with wet gloves on. The system's own per-app switch
    /// is still the hiker's veto.
    static let liveActivities = Self(key: "settings.liveActivitiesEnabled", initial: true)
    /// Whether the app may notice that a paused hike has started moving again,
    /// or that a running one has stopped, and say so. Read by
    /// ``MovementReminderController`` on every decision rather than captured,
    /// so turning it off mid-hike stops the next reminder — and read *before*
    /// a pause arms anything, which is what keeps a pause exactly as cheap as
    /// it was for a hiker who does not want them.
    ///
    /// On. The reminder the hiker never sees costs nothing: a paused
    /// recording is watched by the cheapest delivery Core Location has, and a
    /// paused walk is watched by fixes that were arriving anyway. The failure
    /// it prevents is the expensive one — a hike whose second half is missing
    /// because the hiker set off from lunch without tapping Resume, which no
    /// later screen can put right.
    static let movementReminders = Self(key: "settings.movementRemindersEnabled", initial: true)
    /// Whether a recording pauses itself at a stop and resumes when the hiker
    /// walks on — see ``AutoPauseWatch``. Read by ``HikeRecorder`` at every
    /// decision rather than captured, so turning it off mid-hike stops the
    /// next pause, and hands a pause the app has already made to the hiker.
    ///
    /// On, by the owner's decision (#1470). The stop it takes out of a walk
    /// is one the hiker made, and a pause that began minutes late is counted
    /// from when the stop did, so what it costs a hiker who never looks is a
    /// dotted leg where they stood. A hiker who wants every minute on the
    /// clock turns it off.
    static let autoPause = Self(key: "settings.autoPauseEnabled", initial: true)
    /// Whether a walk says which way to go before each junction on its
    /// trail, and the watch taps — see ``JunctionGuide``. Written by the
    /// button on the map, and read by the guide when it is built and by the
    /// watch link whenever the suite changes.
    ///
    /// Off, by the owner's decision. The warnings speak aloud and keep the
    /// GPS on through a pocketed walk as a recording does, and neither is
    /// something to start for a hiker who has not asked. The button that
    /// turns them on is on the map for every walk.
    static let junctionWarnings = Self(key: "settings.junctionWarningsEnabled", initial: false)
    /// Whether the screens a live hike is watched from may hold the display
    /// awake. Read by ``ScreenWakePolicy`` through the modifier on those
    /// screens rather than captured, so turning it off puts the idle timer
    /// back without leaving the screen — and it is only ever *one* of the
    /// three answers that have to agree, the others being a live subject and
    /// a foreground app.
    ///
    /// Off. The display is the largest single consumer on the device, and a
    /// walk is measured in hours — so the hiker who has not asked for this
    /// keeps every bit of what the other energy policies buy them. The case
    /// it exists for is narrow and real enough to be worth a switch, and
    /// narrow enough not to be worth assuming: see ``ScreenWakePolicy``.
    static let keepScreenAwake = Self(key: "settings.keepScreenAwake", initial: false)
    /// Whether a country's download takes zoom 15 too, with its buildings
    /// and most of its points, for about twice the space — *Extra Detail*
    /// under *Offline Maps*. It changes no country already down, whose row
    /// offers the difference. Read and written by ``OfflineCountries``.
    ///
    /// On, by the owner's decision. Zoom 15 is where a hiker's small points
    /// are, a water tap, a toilet, an information board, as well as the
    /// buildings, and a map without them is less than the one on screen
    /// with a signal. The hiker short of space turns it off and keeps every
    /// path, road and summit for half the bytes.
    static let offlineCountriesDetail = Self(key: "settings.offlineCountriesDetail", initial: true)
    /// Whether a country's download takes its heights too, so a line there
    /// is given its elevation profile with no signal — *Elevation Data*
    /// under *Offline Maps*, on *Extra Detail*'s terms. Read and written by
    /// ``OfflineCountries``.
    ///
    /// On, as *Extra Detail* is. In the mountains the heights cost about a
    /// tenth of an area's map, and without them a trail drawn or found there
    /// has no climb with no signal. Where they cost far more — a vast area,
    /// or ice, such as Brazil, China, Greenland or Antarctica — the row's
    /// size says so before the download, and the hiker turns them off.
    static let offlineCountriesElevation = Self(key: "settings.offlineCountriesElevation", initial: true)
    /// Whether the map around the selected hike is kept as it is browsed —
    /// *Auto-Save Tiles* in Settings; see ``AutoSaveController``, which reads
    /// it at every selection rather than capturing it.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``: it spends
    /// this device's storage on tiles that stay on this device.
    ///
    /// Off, by the owner's decision. It was a switch on every hike, on until
    /// turned off, while browsing was the only way the OpenStreetMap map
    /// could be kept: its tile policy forbids a bulk download. That map is
    /// drawn from the app's own tiles now and downloads by country (*Offline
    /// Maps*), so quietly keeping up to ``AutoSaveTileStore/tileCap`` tiles a
    /// hike is storage nobody asked for. It stays for the maps with no
    /// download of their own, and for a hiker who wants one trail's map
    /// without its country.
    static let autoSaveTiles = Self(key: "settings.autoSaveTilesEnabled", initial: false)
    /// Whether a finished recording is also written to Health as a hiking
    /// workout. ``HealthKitWorkoutWriter`` asks for authorization at the first
    /// export, rather than when this preference changes.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``: authorization
    /// is per-device. A synced switch would raise Health's prompt at the first
    /// export on a phone where the hiker never turned it on, and on one where
    /// Health was refused it would show on and write nothing.
    ///
    /// Off. Everything this app writes elsewhere is the hiker's own library;
    /// Health is somebody else's, and the hiker's most sensitive store, and an
    /// app that helped itself to it because a walk finished would be taking a
    /// decision that is theirs.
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
