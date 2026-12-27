//
//  MapChoiceTests.swift
//  OpenHikesTests
//
//  Which map a choice draws on a light phone and on a dark one.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Map choice")
struct MapChoiceTests {
    nonisolated private struct Pair {
        let light: TileProvider
        let dark: TileProvider
    }

    nonisolated private static let pairs = [
        Pair(light: .openStreetMap, dark: .openHikesDark),
        Pair(light: .openHikesTerrain, dark: .openHikesTerrainDark),
    ]
    nonisolated private static let oneLook = [
        TileProvider.openHikesPaper, .appleMaps, .appleSatellite, .openStreetMapRaster,
    ]

    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "MapChoiceTests-\(UUID().uuidString)"))
    }

    @Test("before anything is chosen, a dark phone draws OpenHikes Dark and a light one OpenHikes")
    func nothingChosen() throws {
        let choice = MapChoice(in: try defaults())
        #expect(choice.provider(onDarkPhone: true) == .openHikesDark)
        #expect(choice.provider(onDarkPhone: false) == .openStreetMap)
    }

    @Test("a map picked in the phone's own appearance follows the phone", arguments: pairs)
    private func followsThePhone(pair: Pair) {
        let inLight = MapChoice(picking: pair.light, onDarkPhone: false)
        let inDark = MapChoice(picking: pair.dark, onDarkPhone: true)
        for choice in [inLight, inDark] {
            #expect(choice.provider(onDarkPhone: false) == pair.light)
            #expect(choice.provider(onDarkPhone: true) == pair.dark)
        }
    }

    @Test("a map picked in the phone's other appearance is drawn in both", arguments: pairs)
    private func staysAsPicked(pair: Pair) {
        for isPhoneDark in [false, true] {
            #expect(MapChoice(picking: pair.dark, onDarkPhone: false).provider(onDarkPhone: isPhoneDark) == pair.dark)
            #expect(MapChoice(picking: pair.light, onDarkPhone: true).provider(onDarkPhone: isPhoneDark) == pair.light)
        }
    }

    @Test("a map with one look is drawn in both appearances", arguments: oneLook, [false, true])
    func oneLookIsNeverSwapped(provider: TileProvider, isPhoneDark: Bool) {
        let choice = MapChoice(picking: provider, onDarkPhone: isPhoneDark)
        #expect(choice.keptProviderID == nil)
        #expect(choice.provider(onDarkPhone: false) == provider)
        #expect(choice.provider(onDarkPhone: true) == provider)
        #expect(TileProvider.otherAppearance(ofProviderID: provider.id) == nil)
    }

    /// What every map chosen before this build has: an id and nothing beside
    /// it.
    @Test("a choice an earlier build stored follows the phone", arguments: pairs)
    private func earlierChoiceFollows(pair: Pair) throws {
        for stored in [pair.light, pair.dark] {
            let defaults = try defaults()
            defaults.set(stored.id, forKey: SettingsKey.tileProviderID)
            let choice = MapChoice(in: defaults)
            #expect(choice.provider(onDarkPhone: false) == pair.light)
            #expect(choice.provider(onDarkPhone: true) == pair.dark)
        }
    }

    @Test("a map the app no longer has is drawn as the default, light or dark as the phone is")
    func retiredMap() {
        let choice = MapChoice(providerID: "stadia-outdoors")
        #expect(choice.provider(onDarkPhone: false) == .openStreetMap)
        #expect(choice.provider(onDarkPhone: true) == .openHikesDark)
    }

    /// An older build on another device can still choose one.
    @Test("a map kept once is not what a retired map is drawn as")
    func retiredMapIsNotTheKeptOne() throws {
        let defaults = try defaults()
        MapChoice(picking: .openStreetMap, onDarkPhone: true).store(in: defaults)
        defaults.set("stadia-outdoors", forKey: SettingsKey.tileProviderID)
        #expect(MapChoice(in: defaults).provider(onDarkPhone: true) == .openHikesDark)
    }

    @Test("a choice is read back as it was stored, and picking a map that follows clears a kept one")
    func roundTrip() throws {
        let defaults = try defaults()
        MapChoice(picking: .openHikesDark, onDarkPhone: false).store(in: defaults)
        #expect(MapChoice(in: defaults).provider(onDarkPhone: false) == .openHikesDark)

        MapChoice(picking: .openStreetMap, onDarkPhone: false).store(in: defaults)
        MapChoice(picking: .openHikesDark, onDarkPhone: true).store(in: defaults)
        #expect(MapChoice(in: defaults).provider(onDarkPhone: false) == .openStreetMap)
    }

    /// An older build on the hiker's other device writes the map alone.
    @Test("a map chosen elsewhere is not kept because an earlier one was")
    func keptMapIsNamed() throws {
        let defaults = try defaults()
        MapChoice(picking: .openStreetMap, onDarkPhone: true).store(in: defaults)
        defaults.set(TileProvider.openHikesTerrain.id, forKey: SettingsKey.tileProviderID)
        #expect(MapChoice(in: defaults).provider(onDarkPhone: true) == .openHikesTerrainDark)
    }

    @Test("a pair is one map in light colors and one in dark, and each names the other", arguments: pairs)
    private func pairing(pair: Pair) {
        #expect(!pair.light.vectorPalette.isDark)
        #expect(pair.dark.vectorPalette.isDark)
        #expect(TileProvider.otherAppearance(ofProviderID: pair.light.id) == pair.dark)
        #expect(TileProvider.otherAppearance(ofProviderID: pair.dark.id) == pair.light)
    }
}
