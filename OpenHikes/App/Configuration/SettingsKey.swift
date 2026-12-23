//
//  SettingsKey.swift
//  OpenHikes
//
//  The `UserDefaults` / `@AppStorage` keys the app persists across launches,
//  apart from the hiker's switches, which are each a ``SettingsSwitch``. The
//  strings are a storage contract: changing one silently drops the stored
//  setting on the next launch.
//
//  A key is this device's alone unless ``SyncedSetting/all`` lists it.
//

import Foundation

nonisolated enum SettingsKey {
    static let tileProviderID = "settings.tileProviderID"
    /// The chosen map's id where it does not follow the phone's appearance,
    /// and empty or absent otherwise. See ``MapChoice``.
    static let keptTileProviderID = "settings.keptTileProviderID"
    /// How the hike list is ordered: see ``HikeListSort``.
    static let hikeListSort = "settings.hikeListSort"
    /// The last-selected hike's `id.uuidString`. It restores the selection at
    /// launch, and tells `BackgroundTrailTracker` which hike to match a fix
    /// against on a background relaunch, which has no selection in memory.
    static let lastSelectedHikeID = "selection.lastHikeID"
    /// How far along the tracked hike the last background fix matched, in
    /// meters, so that a relaunched match resumes from there. Absent means
    /// there is no continuity reference yet, so a new selection removes it
    /// rather than writing zero.
    static let lastMatchedDistance = "trailTracking.lastMatchedDistance"
    /// Whether the app is certain CoreLocation holds no trail-proximity
    /// condition for it. Not a preference: a `CLMonitor`'s conditions outlive
    /// the process that added them, and asking means opening the monitor, a
    /// `CLLocationManager` and an XPC connection. Absent means "unknown",
    /// never "cleared".
    static let trailRegionCleared = "trailTracking.regionCleared"
    /// The last weather reading and the subject it was for, as JSON, so the
    /// badge is on screen before the first network round trip. See
    /// ``WeatherReadingStore``.
    static let lastWeatherReading = "weather.lastReading"
    /// The name a hiker's shared hikes are published under, as they last typed
    /// it. Asked for rather than read from `CKUserIdentity`, which needs a
    /// discoverability prompt and hands back a name they never chose to attach
    /// to a trail.
    static let communityAuthorName = "community.authorName"
    /// The people this device has blocked, JSON-encoded: see
    /// ``CommunityBlockList``. Never synced, by decision: browsing needs no
    /// account, so a block has to work on a signed-out phone.
    static let communityBlockedAuthors = "community.blockedAuthors"
    /// The places the trail maker's stop search was used to pick, newest
    /// first, JSON-encoded: see ``TrailStopRecents``.
    static let trailStopRecents = "maker.recentStops"
    /// The kinds of place *Search this area* has been told to leave out, as
    /// ``TrailPlaceSymbol`` raw values. ``TrailPlaceFilter`` says why the
    /// switched-off ones are stored.
    static let trailPlaceHiddenSymbols = "maker.hiddenPlaceSymbols"
    /// Whether the maker's places are off the map and out of its save. The
    /// *off* position is stored, so a missing key shows them. See
    /// ``TrailPlaceFilter/placesShown``.
    static let trailPlacesHidden = "maker.placesHidden"
    /// Whether *Search This Area* has stopped asking Wikimedia Commons. The
    /// *off* position is stored, so a missing key shows the photographs. See
    /// ``TrailPlaceFilter/photosShown``.
    static let trailPhotosHidden = "maker.photosHidden"
    /// Whether a saved hike's places are off the map. The *off* position is
    /// stored, so a missing key draws them. See
    /// ``TrailPlacePinController/showsPins``.
    static let trailPlacePinsHidden = "places.pinsHidden"
    /// What the selected hike's line is coloured by on the map, a
    /// ``RouteColoring`` raw value: see ``RouteShading``.
    static let routeColoring = "map.routeColoring"
    /// The on/off *Difficulty Colors* switch ``routeColoring`` replaced. Read
    /// only while that key is absent, so a hiker who had turned the colours
    /// off finds them off.
    static let legacyRouteDifficultyColors = "map.routeDifficultyColors"
    /// How a walk's share card was last laid out, a JSON ``WalkShareLayout``,
    /// so the next one opens the same way.
    static let walkShareLayout = "share.walkCardLayout"
    /// The hikes sent to the watch from their screens, newest send first,
    /// JSON-encoded: see ``WatchSentHikes``.
    static let watchSentHikes = "watch.sentHikes"
}
