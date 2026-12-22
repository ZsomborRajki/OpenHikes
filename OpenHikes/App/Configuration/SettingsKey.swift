//
//  SettingsKey.swift
//  OpenHikes
//
//  The `UserDefaults` / `@AppStorage` keys the app persists across launches,
//  apart from the hiker's switches, which are each a ``SettingsSwitch``.
//  Collected here rather than beside whichever feature happens to read them
//  first: several are written by one subsystem and read by another. The string
//  values are a storage contract — changing one silently drops the stored
//  setting on the next launch.
//
//  Nothing here configures networking. What the app puts on the radio is
//  decided from live conditions by ``TileNetworkPolicy``, not from a switch
//  the hiker had to find before they set off.
//

import Foundation

/// UserDefaults / `@AppStorage` key shared between the settings UI and the map.
nonisolated enum SettingsKey {
    static let tileProviderID = "settings.tileProviderID"
    /// How the hike list is ordered — see ``HikeListSort``. A preference about
    /// this screen on this device rather than a fact about the library, so it
    /// sits here with the other settings rather than traveling with the
    /// hikes.
    static let hikeListSort = "settings.hikeListSort"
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
    /// The last entitlement ``MapEntitlementStore`` resolved, remembered so a
    /// cold launch draws the right map before StoreKit answers.
    ///
    /// Deliberately *not* synced, and deliberately not authoritative: it is a
    /// hint about this device's last known answer, overwritten the moment
    /// `Transaction.currentEntitlements` returns. See
    /// ``MapEntitlementStore/init(defaults:currentEntitlements:)`` for what it
    /// is and is not for.
    static let lastKnownMapEntitlement = "purchases.lastKnownMapEntitlement"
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
