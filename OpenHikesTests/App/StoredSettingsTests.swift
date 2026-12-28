//
//  StoredSettingsTests.swift
//  OpenHikesTests
//
//  `StoredSettings` stands in for `@AppStorage`, so it has to read what one
//  would, with the same fallback for a key nothing has written, and follow every
//  writer, while waking its readers only for the key that changed. Its map is
//  the one drawn, which can differ from the one stored: see ``MapChoice``. Why
//  it exists at all is `AppStorageInvalidationTests`.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Stored settings")
struct StoredSettingsTests {
    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "StoredSettingsTests-\(UUID().uuidString)"))
    }

    @Test("an untouched suite reads the defaults the @AppStorage declarations had")
    func untouchedSuiteReadsTheDefaults() throws {
        let settings = StoredSettings(defaults: try defaults())

        #expect(settings.tileProviderID == TileProvider.default.id)
        #expect(settings.showsHikingRoutes == SettingsSwitch.hikingRoutes.initial)
        #expect(settings.hikeListSort == HikeListSort.newest.rawValue)
        #expect(settings.savesPhotosToLibrary == SettingsSwitch.savePhotosToLibrary.initial)
        #expect(settings.autoSavesTiles == SettingsSwitch.autoSaveTiles.initial)
        #expect(settings.addsCommonsPhotos == SettingsSwitch.commonsPhotos.initial)
        #expect(settings.keepsScreenAwake == SettingsSwitch.keepScreenAwake.initial)
    }

    @Test("a write made elsewhere is read back before the write returns")
    func followsWritesMadeElsewhere() throws {
        let defaults = try defaults()
        let settings = StoredSettings(defaults: defaults)

        // What the settings screen's `@AppStorage` bindings and iCloud's
        // mirror do: write the suite, not this.
        defaults.set(TileProvider.openHikesTerrain.id, forKey: SettingsKey.tileProviderID)
        defaults.set(!SettingsSwitch.hikingRoutes.initial, forKey: SettingsSwitch.hikingRoutes.key)
        defaults.set(HikeListSort.longest.rawValue, forKey: SettingsKey.hikeListSort)
        defaults.set(!SettingsSwitch.savePhotosToLibrary.initial, forKey: SettingsSwitch.savePhotosToLibrary.key)
        defaults.set(!SettingsSwitch.autoSaveTiles.initial, forKey: SettingsSwitch.autoSaveTiles.key)
        defaults.set(!SettingsSwitch.commonsPhotos.initial, forKey: SettingsSwitch.commonsPhotos.key)
        defaults.set(!SettingsSwitch.keepScreenAwake.initial, forKey: SettingsSwitch.keepScreenAwake.key)

        #expect(settings.tileProviderID == TileProvider.openHikesTerrain.id)
        #expect(settings.showsHikingRoutes == !SettingsSwitch.hikingRoutes.initial)
        #expect(settings.hikeListSort == HikeListSort.longest.rawValue)
        #expect(settings.savesPhotosToLibrary == !SettingsSwitch.savePhotosToLibrary.initial)
        #expect(settings.autoSavesTiles == !SettingsSwitch.autoSaveTiles.initial)
        #expect(settings.addsCommonsPhotos == !SettingsSwitch.commonsPhotos.initial)
        #expect(settings.keepsScreenAwake == !SettingsSwitch.keepScreenAwake.initial)
    }

    @Test("a write beside a setting wakes nobody reading it")
    func unrelatedWritesWakeNoReader() async throws {
        let defaults = try defaults()
        let settings = StoredSettings(defaults: defaults)
        let provider = ObservationCounter { _ = settings.tileProviderID }
        let routes = ObservationCounter { _ = settings.showsHikingRoutes }
        await provider.settle()

        for fix in 1...5 {
            defaults.set(Double(fix) * 25, forKey: SettingsKey.lastMatchedDistance)
        }
        defaults.set(TileProvider.openHikesTerrain.id, forKey: SettingsKey.tileProviderID)
        await provider.settle()

        #expect(provider.count == 1, "the one write to its own key, and nothing for the five beside it")
        #expect(routes.count == 0)
    }

    @Test("the list's order is remembered where the next launch reads it")
    func listOrderIsWrittenThrough() throws {
        let defaults = try defaults()
        let settings = StoredSettings(defaults: defaults)

        settings.setHikeListSort(HikeListSort.longest.rawValue)

        #expect(settings.hikeListSort == HikeListSort.longest.rawValue)
        #expect(defaults.string(forKey: SettingsKey.hikeListSort) == HikeListSort.longest.rawValue)
        #expect(StoredSettings(defaults: defaults).hikeListSort == HikeListSort.longest.rawValue)
    }

    @Test("choosing a routes card changes the map and survives a relaunch")
    func choosesHikingRoutes() throws {
        let defaults = try defaults()
        let settings = StoredSettings(defaults: defaults)
        for choice in [!SettingsSwitch.hikingRoutes.initial, SettingsSwitch.hikingRoutes.initial] {
            settings.setHikingRoutes(choice)
            #expect(settings.showsHikingRoutes == choice)
            #expect(StoredSettings(defaults: defaults).showsHikingRoutes == choice)
        }
    }

    @Test("the map turns with the phone, and the choice stays as it was made")
    func mapFollowsThePhone() throws {
        let defaults = try defaults()
        let settings = StoredSettings(defaults: defaults)
        settings.chooseMap(.openHikesTerrain)

        settings.phoneAppearanceDidChange(isDark: true)
        #expect(settings.tileProviderID == TileProvider.openHikesTerrainDark.id)
        #expect(
            defaults.string(forKey: SettingsKey.tileProviderID) == TileProvider.openHikesTerrain.id,
            "it travels through iCloud, to devices that may be light"
        )

        settings.phoneAppearanceDidChange(isDark: false)
        #expect(settings.tileProviderID == TileProvider.openHikesTerrain.id)
    }

    @Test("a tapped card is the map drawn, suiting the phone or not", arguments: TileProvider.all, [false, true])
    func anyCardCanBeChosen(provider: TileProvider, isPhoneDark: Bool) throws {
        let settings = StoredSettings(defaults: try defaults())
        settings.phoneAppearanceDidChange(isDark: isPhoneDark)

        settings.chooseMap(provider)

        #expect(settings.tileProviderID == provider.id)
    }

    @Test("the OpenHikes map is chosen as the phone is, and follows it")
    func openHikesMapSuitsThePhone() throws {
        let settings = StoredSettings(defaults: try defaults())
        settings.phoneAppearanceDidChange(isDark: true)
        settings.chooseMap(.appleMaps)

        settings.chooseOpenHikesMap()
        #expect(settings.tileProviderID == TileProvider.openHikesDark.id)

        settings.phoneAppearanceDidChange(isDark: false)
        #expect(settings.tileProviderID == TileProvider.openStreetMap.id)
    }

    @Test("a map chosen here is the one Map Modes and the next launch read")
    func mapIsWrittenThrough() throws {
        let defaults = try defaults()
        defaults.set(TileProvider.openHikesTerrain.id, forKey: SettingsKey.tileProviderID)
        let settings = StoredSettings(defaults: defaults)

        settings.chooseMap(.openStreetMap)

        #expect(settings.tileProviderID == TileProvider.openStreetMap.id)
        #expect(defaults.string(forKey: SettingsKey.tileProviderID) == TileProvider.openStreetMap.id)
        #expect(StoredSettings(defaults: defaults).tileProviderID == TileProvider.openStreetMap.id)
    }
}
