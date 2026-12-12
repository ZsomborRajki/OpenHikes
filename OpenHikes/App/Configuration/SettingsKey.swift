//
//  SettingsKey.swift
//  OpenHikes
//
//  The `UserDefaults` / `@AppStorage` keys the app persists across launches,
//  and the defaults for the ones where "absent" and "false" are different
//  answers. Collected here rather than beside whichever feature happens to
//  read them first: the keys span selection, background tracking, tiles,
//  photos and iCloud sync, and several are written by one subsystem and read
//  by another. The string values are a storage contract — changing one
//  silently drops the stored setting on the next launch.
//
//  Nothing here configures networking. What the app puts on the radio is
//  decided from live conditions by ``TileNetworkPolicy``, not from a switch
//  the hiker had to find before they set off.
//

import Foundation

/// UserDefaults / `@AppStorage` key shared between the settings UI and the map.
nonisolated enum SettingsKey {
    static let tileProviderID = "settings.tileProviderID"
    /// Whether OpenStreetMap's hiking routes are drawn over the selected
    /// map — see ``TileLayer/hikingRoutes``. Synced through
    /// ``SyncedSettingsMirror`` beside ``tileProviderID``: it is a choice of
    /// what the map looks like, which is the person's rather than the phone's.
    static let showsHikingRoutes = "settings.showsHikingRoutes"
    /// How the hike list is ordered — see ``HikeListSort``. A preference about
    /// this screen on this device rather than a fact about the library, so it
    /// sits here with the other settings rather than traveling with the
    /// hikes.
    static let hikeListSort = "settings.hikeListSort"
    /// Whether Background Trail Tracking is on, read by `BackgroundTrailTracker`
    /// at launch to decide whether to re-arm significant-change monitoring.
    static let backgroundTrackingEnabled = "settings.backgroundTrackingEnabled"
    /// The last-selected hike's `id.uuidString`, written by `OpenHikesModel` on
    /// every selection change. Serves two purposes: restoring the selection
    /// on a normal launch, and telling `BackgroundTrailTracker` which hike to
    /// match a fix against on a background relaunch, which has no in-memory
    /// selection to read.
    static let lastSelectedHikeID = "selection.lastHikeID"
    /// How far along the tracked hike the last background fix matched, in
    /// metres. `BackgroundTrailTracker` carries this across process launches so
    /// a relaunched match resumes from the previous position rather than
    /// re-deriving it; absent means "no continuity reference yet", which is why
    /// it is removed rather than zeroed when the selection changes.
    static let lastMatchedDistance = "trailTracking.lastMatchedDistance"
    /// Whether the app is certain CoreLocation holds no trail-proximity
    /// condition for it.
    ///
    /// Not a preference — a fact about a store this app cannot read. The
    /// conditions a `CLMonitor` holds outlive the process that added them, so
    /// "is one registered?" can only be answered by opening the monitor, which
    /// is a `CLLocationManager` and an XPC connection. This records the one
    /// answer worth caching: once a launch has removed whatever was there, a
    /// launch with Background Trail Tracking off never needs to ask again. Set
    /// back to `false` by anything that registers a condition. Absent means
    /// "unknown", which is why it is only ever read as "cleared or not".
    static let trailRegionCleared = "trailTracking.regionCleared"
    /// The last weather reading and the subject it was for, as JSON. Written
    /// by ``WeatherReadingStore`` on every successful fetch and read once at
    /// launch, so the badge is on screen before the first network round trip
    /// rather than half a minute after it.
    ///
    /// A hint, never authoritative: it is drawn dimmed if it is old, by the
    /// same rule that dims a reading fetched in this session.
    static let lastWeatherReading = "weather.lastReading"
    /// Whether a photo taken in OpenHikes is also written to the system photo
    /// library. Off unless the user turns it on. ``PhotoLibraryWriter`` asks
    /// for add-only access at save time rather than when the switch is flipped.
    ///
    /// The system `PhotosPicker` needs no photo-library permission. *Find
    /// Photos* independently requests read/write access through
    /// ``PhotosLibraryReader/requestAccess()`` when the hiker asks to scan.
    static let savePhotosToLibrary = "settings.savePhotosToLibrary"
    /// Whether a hike with no photographs is given Wikimedia Commons'
    /// along its line the first time it is opened — see
    /// ``HikeCommonsPhotos``. Read by the hike's photo section through
    /// ``StoredSettings``, which withdraws a question already out when it is
    /// turned off, and synced, because the hikes it adds to are.
    static let commonsPhotosEnabled = "settings.commonsPhotosEnabled"
    /// Whether hikes and their photos are mirrored through the user's private
    /// iCloud database. Read by ``CloudSyncCoordinator`` at launch, and the
    /// only one of the three reasons sync might be idle that the app decides
    /// for itself — the other two are the Apple Account and the test guard.
    static let cloudSyncEnabled = "settings.cloudSyncEnabled"
    /// Whether an active recording or followed trail puts a Live Activity on
    /// the Lock Screen and in the Dynamic Island. Read by
    /// ``HikeLiveActivityController`` on every update rather than captured, so
    /// turning it off mid-walk takes the activity down on the next fix.
    ///
    /// This is the app's half of the answer; the system's per-app Live
    /// Activities switch is the other half, and both have to say yes.
    static let liveActivitiesEnabled = "settings.liveActivitiesEnabled"
    /// The last entitlement ``MapEntitlementStore`` resolved, remembered so a
    /// cold launch draws the right map before StoreKit answers.
    ///
    /// Deliberately *not* synced, and deliberately not authoritative: it is a
    /// hint about this device's last known answer, overwritten the moment
    /// `Transaction.currentEntitlements` returns. See
    /// ``MapEntitlementStore/init(defaults:currentEntitlements:)`` for what it
    /// is and is not for.
    static let lastKnownMapEntitlement = "purchases.lastKnownMapEntitlement"
    /// Whether the app may notice that a paused hike has started moving again,
    /// or that a running one has stopped, and say so. Read by
    /// ``MovementReminderController`` on every decision rather than captured,
    /// so turning it off mid-hike stops the next reminder — and read *before*
    /// a pause arms anything, which is what keeps a pause exactly as cheap as
    /// it was for a hiker who does not want them.
    static let movementRemindersEnabled = "settings.movementRemindersEnabled"
    /// Whether a recording pauses itself at a stop and resumes when the hiker
    /// walks on — see ``AutoPauseWatch``. Read by ``HikeRecorder`` at every
    /// decision rather than captured, so turning it off mid-hike stops the
    /// next pause, and hands a pause the app has already made to the hiker.
    static let autoPauseEnabled = "settings.autoPauseEnabled"
    /// Whether a walk says which way to go before each junction on its
    /// trail, and the watch taps — see ``JunctionGuide``. Written by the
    /// button on the map, and read by the guide when it is built and by the
    /// watch link whenever the suite changes.
    static let junctionWarningsEnabled = "settings.junctionWarningsEnabled"
    /// Whether the screens a live hike is watched from may hold the display
    /// awake. Read by ``ScreenWakePolicy`` through the modifier on those
    /// screens rather than captured, so turning it off puts the idle timer
    /// back without leaving the screen — and it is only ever *one* of the
    /// three answers that have to agree, the others being a live subject and
    /// a foreground app.
    static let keepScreenAwake = "settings.keepScreenAwake"
    /// Whether a country's download takes zoom 15 too, with its buildings
    /// and most of its points, for about twice the space — *Extra Detail*
    /// under *Offline Maps*. It changes no country already down, whose row
    /// offers the difference. Read and written by ``OfflineCountries``.
    static let offlineCountriesDetail = "settings.offlineCountriesDetail"
    /// Whether a country's download takes its heights too, so a line there
    /// is given its elevation profile with no signal — *Elevation Data*
    /// under *Offline Maps*, on *Extra Detail*'s terms. Read and written by
    /// ``OfflineCountries``.
    static let offlineCountriesElevation = "settings.offlineCountriesElevation"
    /// Whether the map around the selected hike is kept as it is browsed —
    /// *Auto-Save Tiles* in Settings; see ``AutoSaveController``, which reads
    /// it at every selection rather than capturing it.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``: it spends
    /// this device's storage on tiles that stay on this device.
    static let autoSaveTilesEnabled = "settings.autoSaveTilesEnabled"
    /// Whether a finished recording is also written to Health as a hiking
    /// workout.
    ///
    /// Off until a hiker turns it on. ``HealthKitWorkoutWriter`` asks for
    /// authorization at the first export, rather than when this preference
    /// changes. Health is the hiker's most sensitive store and the app has no
    /// business writing to it because they recorded a walk.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``: authorization
    /// is per-device. A synced switch would raise Health's prompt at the first
    /// export on a phone where the hiker never turned it on, and on one where
    /// Health was refused it would show on and write nothing.
    static let savesHikesToHealth = "settings.savesHikesToHealth"
    /// The name a hiker's shared hikes are published under, as they last
    /// typed it.
    ///
    /// Remembered rather than asked for every time, and asked for rather than
    /// derived: the alternative is `CKUserIdentity`, which needs a
    /// discoverability prompt about the hiker's Apple Account and hands back
    /// a name they never chose to attach to a trail. This is the one they did.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``. It travels on
    /// the submission itself, and a value that mirrored as well would be a
    /// second copy of the same fact that could disagree with what was
    /// published.
    static let communityAuthorName = "community.authorName"
    /// The people this device has blocked, JSON-encoded — see
    /// ``CommunityBlockList``, which owns the shape and the reasoning.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``, for the
    /// reason browsing needs no account in the first place: a block has to
    /// work on a signed-out phone, and a value that only travelled for hikers
    /// with iCloud on would be a feature that quietly exists for some of them.
    /// The cost is that the list does not follow the hiker to a new phone,
    /// which is the smaller half — they can block again, and the alternative
    /// is a block that does not work at all where there is nothing to sync
    /// with.
    static let communityBlockedAuthors = "community.blockedAuthors"
    /// The places the trail maker's stop search was used to pick, newest
    /// first, JSON-encoded — see ``TrailStopRecents``, which owns the shape.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``: it is a
    /// convenience of this device's search field, and it never leaves the
    /// phone.
    static let trailStopRecents = "maker.recentStops"
    /// The kinds of place the trail maker's *Search this area* has been told
    /// to leave out, as ``TrailPlaceSymbol`` raw values — see
    /// ``TrailPlaceFilter``, which owns why it is the switched-off ones that
    /// are stored.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``, for the
    /// reason ``trailStopRecents`` is not: it is about this device's map.
    static let trailPlaceHiddenSymbols = "maker.hiddenPlaceSymbols"
    /// Whether the switch beside the maker's *Search This Area* heading has
    /// taken the drawing's places off the map and out of its save — see
    /// ``TrailPlaceFilter/placesShown``. The *off* position is stored, so a
    /// missing key shows them.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``, for the
    /// reason ``trailStopRecents`` is not: it is about this device's map.
    static let trailPlacesHidden = "maker.placesHidden"
    /// Whether the *Photos* chip under the maker's *Search This Area* has
    /// been turned off, which stops that search asking Wikimedia Commons —
    /// see ``TrailPlaceFilter/photosShown``. The *off* position is stored, so
    /// a missing key shows them.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``, for the
    /// reason ``trailStopRecents`` is not: it is about this device's map.
    static let trailPhotosHidden = "maker.photosHidden"
    /// Whether the switch beside a saved hike's *Places* heading has taken
    /// its places off the map — see ``TrailPlacePinController/showsPins``.
    /// The *off* position is stored, so a missing key draws them.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``, for the
    /// reason ``trailStopRecents`` is not: it is about this device's map.
    static let trailPlacePinsHidden = "places.pinsHidden"
    /// What the selected hike's line is coloured by on the map — a
    /// ``RouteColoring`` raw value; see ``RouteShading``.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``, for the
    /// reason ``trailStopRecents`` is not: it is about this device's map.
    static let routeColoring = "map.routeColoring"
    /// The on/off *Difficulty Colors* switch ``routeColoring`` replaced. Read
    /// only while that key is still absent, so a hiker who had turned the
    /// colours off finds them off rather than back on — see
    /// ``RouteShading``'s init.
    static let legacyRouteDifficultyColors = "map.routeDifficultyColors"
    /// Where a walk's share card put its two boxes, how big, in which style
    /// and with which figures — a JSON ``WalkShareLayout``, so the next card
    /// opens the way the last one was sent. About this device's habit rather
    /// than the library, so never synced.
    static let walkShareLayout = "share.walkCardLayout"
    /// The hikes sent to the watch from their screens, newest send first,
    /// JSON-encoded — see ``WatchSentHikes``, which owns the shape, and
    /// ``WatchSessionCoordinator``, which reads and writes it.
    ///
    /// Deliberately not synced through ``SyncedSettingsMirror``: a watch is
    /// paired with one phone, and what it keeps is that phone's to say.
    static let watchSentHikes = "watch.sentHikes"
}

/// Defaults for keys where "absent" and "false" are different answers, so the
/// settings screen and every non-SwiftUI reader start from the same value.
nonisolated enum SettingsDefault {
    /// Off. A second copy in the user's photo library is a reasonable thing to
    /// want and an unreasonable thing to assume: it costs storage, it mixes
    /// trail pictures into a library the user curates themselves, and it needs
    /// the add-only access described on ``SettingsKey/savePhotosToLibrary``.
    /// The app's own copy is the one the hike depends on either way.
    static let savePhotosToLibrary = false
    /// On, by the owner's decision (#1955). A hike with nothing on its strip
    /// gains openly licensed pictures of the ground it crosses, each credited
    /// and deletable. A hiker who would rather not send a hike's line to
    /// Wikimedia, or keep strangers' pictures on their walks, turns it off.
    static let commonsPhotosEnabled = true
    /// On. Unlike the photo-library switch this costs the user nothing they
    /// did not already have — it is their own private iCloud storage, holding
    /// data they created, readable by nobody else — and the failure it
    /// prevents is the one people notice: a replaced phone that opens to an
    /// empty hikes list because a switch was never found.
    static let cloudSyncEnabled = true
    /// On. The walk is already happening and the phone is already awake for
    /// it — the location background mode runs for the whole hike — so the
    /// activity costs a redraw every twenty seconds rather than any new
    /// wakeups, and it is the difference between glancing at a Lock Screen and
    /// unlocking a phone with wet gloves on. The system's own per-app switch
    /// is still the hiker's veto.
    static let liveActivitiesEnabled = true
    /// On. The reminder the hiker never sees costs nothing: a paused
    /// recording is watched by the cheapest delivery Core Location has, and a
    /// paused walk is watched by fixes that were arriving anyway. The failure
    /// it prevents is the expensive one — a hike whose second half is missing
    /// because the hiker set off from lunch without tapping Resume, which no
    /// later screen can put right.
    static let movementRemindersEnabled = true
    /// On, by the owner's decision (#1470). The stop it takes out of a walk
    /// is one the hiker made, and a pause that began minutes late is counted
    /// from when the stop did, so what it costs a hiker who never looks is a
    /// dotted leg where they stood. A hiker who wants every minute on the
    /// clock turns it off.
    static let autoPauseEnabled = true
    /// Off, by the owner's decision. The warnings speak aloud and keep the
    /// GPS on through a pocketed walk as a recording does, and neither is
    /// something to start for a hiker who has not asked. The button that
    /// turns them on is on the map for every walk.
    static let junctionWarningsEnabled = false
    /// Off. The display is the largest single consumer on the device, and a
    /// walk is measured in hours — so the hiker who has not asked for this
    /// keeps every bit of what the other energy policies buy them. The case
    /// it exists for is narrow and real enough to be worth a switch, and
    /// narrow enough not to be worth assuming: see ``ScreenWakePolicy``.
    static let keepScreenAwake = false
    /// On, by the owner's decision. Zoom 15 is where a hiker's small points
    /// are, a water tap, a toilet, an information board, as well as the
    /// buildings, and a map without them is less than the one on screen
    /// with a signal. The hiker short of space turns it off and keeps every
    /// path, road and summit for half the bytes.
    static let offlineCountriesDetail = true
    /// On, as *Extra Detail* is. In the mountains the heights cost about a
    /// tenth of an area's map, and without them a trail drawn or found there
    /// has no climb with no signal. Where they cost far more — a vast area,
    /// or ice, such as Brazil, China, Greenland or Antarctica — the row's
    /// size says so before the download, and the hiker turns them off.
    static let offlineCountriesElevation = true
    /// Off, by the owner's decision. It was a switch on every hike, on until
    /// turned off, while browsing was the only way the OpenStreetMap map
    /// could be kept: its tile policy forbids a bulk download. That map is
    /// drawn from the app's own tiles now and downloads by country (*Offline
    /// Maps*), so quietly keeping up to ``AutoSaveTileStore/tileCap`` tiles a
    /// hike is storage nobody asked for. It stays for the maps with no
    /// download of their own, and for a hiker who wants one trail's map
    /// without its country.
    static let autoSaveTilesEnabled = false
    /// On. The marked routes are what a hiking map is read for, and the app
    /// draws them itself from squares it keeps once they have been seen, so
    /// the layer costs a new area a few hundred kilobytes and nobody's server
    /// a request. It was off while it was Waymarked Trails' tiles: a second
    /// request for every one the map made, to a server a volunteer runs. A
    /// hiker who switched it off keeps it off: a stored answer outranks this.
    static let showsHikingRoutes = true
    /// Off. Everything this app writes elsewhere is the hiker's own library;
    /// Health is somebody else's, and an app that helped itself to it because
    /// a walk finished would be taking a decision that is theirs.
    static let savesHikesToHealth = false
    /// Elevation. Every hike with heights has an answer — recorded, imported
    /// or drawn in the maker — where a difficulty grade needs OpenStreetMap to
    /// have tagged the way and the trail graph to have downloaded, and it is
    /// measured from the route alone, offline and at once. Where the route has
    /// no heights the line keeps the hike's own colour.
    static let routeColoring = RouteColoring.elevation
}
