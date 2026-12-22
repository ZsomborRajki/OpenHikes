//
//  SettingsSwitchTests.swift
//  OpenHikesTests
//
//  The storage contract of the hiker's settings, spelled out: the strings are
//  written here again on purpose, because every install already holds them.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Settings switches")
struct SettingsSwitchTests {
    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "SettingsSwitchTests-\(UUID().uuidString)"))
    }

    @Test("each switch keeps its stored key, and what it is until it is changed", arguments: [
        (SettingsSwitch.hikingRoutes, "settings.showsHikingRoutes", true),
        (.backgroundTracking, "settings.backgroundTrackingEnabled", false),
        (.savePhotosToLibrary, "settings.savePhotosToLibrary", false),
        (.commonsPhotos, "settings.commonsPhotosEnabled", true),
        (.cloudSync, "settings.cloudSyncEnabled", true),
        (.liveActivities, "settings.liveActivitiesEnabled", true),
        (.movementReminders, "settings.movementRemindersEnabled", true),
        (.autoPause, "settings.autoPauseEnabled", true),
        (.junctionWarnings, "settings.junctionWarningsEnabled", false),
        (.keepScreenAwake, "settings.keepScreenAwake", false),
        (.offlineCountriesDetail, "settings.offlineCountriesDetail", true),
        (.offlineCountriesElevation, "settings.offlineCountriesElevation", true),
        (.autoSaveTiles, "settings.autoSaveTilesEnabled", false),
        (.saveHikesToHealth, "settings.savesHikesToHealth", false),
    ])
    func switchContract(setting: SettingsSwitch, key: String, initial: Bool) throws {
        #expect(setting.key == key)
        #expect(setting.initial == initial)

        let defaults = try defaults()
        #expect(defaults.isOn(setting) == initial, "nobody has touched it")
        for stored in [true, false] {
            defaults.set(stored, forKey: key)
            #expect(defaults.isOn(setting) == stored, "a stored answer outranks the initial one")
        }
    }

    @Test("the keys that are not switches keep their strings", arguments: [
        (SettingsKey.tileProviderID, "settings.tileProviderID"),
        (SettingsKey.hikeListSort, "settings.hikeListSort"),
        (SettingsKey.lastSelectedHikeID, "selection.lastHikeID"),
        (SettingsKey.lastMatchedDistance, "trailTracking.lastMatchedDistance"),
        (SettingsKey.trailRegionCleared, "trailTracking.regionCleared"),
        (SettingsKey.lastWeatherReading, "weather.lastReading"),
        (SettingsKey.lastKnownMapEntitlement, "purchases.lastKnownMapEntitlement"),
        (SettingsKey.communityAuthorName, "community.authorName"),
        (SettingsKey.communityBlockedAuthors, "community.blockedAuthors"),
        (SettingsKey.trailStopRecents, "maker.recentStops"),
        (SettingsKey.trailPlaceHiddenSymbols, "maker.hiddenPlaceSymbols"),
        (SettingsKey.trailPlacesHidden, "maker.placesHidden"),
        (SettingsKey.trailPhotosHidden, "maker.photosHidden"),
        (SettingsKey.trailPlacePinsHidden, "places.pinsHidden"),
        (SettingsKey.routeColoring, "map.routeColoring"),
        (SettingsKey.legacyRouteDifficultyColors, "map.routeDifficultyColors"),
        (SettingsKey.walkShareLayout, "share.walkCardLayout"),
        (SettingsKey.watchSentHikes, "watch.sentHikes"),
    ])
    func keyContract(key: String, stored: String) {
        #expect(key == stored)
    }

    @Test("a line is colored by elevation until the hiker chooses")
    func routeColoringStartsAsElevation() {
        #expect(RouteColoring.initial == .elevation)
    }
}
