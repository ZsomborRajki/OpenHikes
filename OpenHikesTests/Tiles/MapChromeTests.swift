//
//  MapChromeTests.swift
//  OpenHikesTests
//
//  The controls over the map take the map's appearance: light over every
//  tile map drawn light at every hour, dark over the OpenHikes map in its
//  dark colors, with its relief or without, and the phone's over Apple's
//  maps.
//

@testable import OpenHikes
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Map chrome")
struct MapChromeTests {
    nonisolated private static let darkMaps = [TileProvider.openHikesDark, .openHikesTerrainDark]
    nonisolated private static let lightMaps = Fixture.rasterProviders.filter { !darkMaps.contains($0) }

    @Test("the controls are light over every map drawn light", arguments: lightMaps)
    func lightTiles(provider: TileProvider) {
        #expect(provider.renderedBase.chrome == .light)
    }

    @Test("the controls are dark over the OpenHikes map in its dark colors", arguments: darkMaps)
    func darkTiles(provider: TileProvider) {
        #expect(provider.renderedBase.chrome == .dark)
        #expect(provider.vectorPalette.isDark)
    }

    @Test("the controls follow the phone over Apple's maps", arguments: [
        TileProvider.appleMaps, TileProvider.appleSatellite,
    ])
    func systemMaps(apple: TileProvider) {
        #expect(apple.renderedBase.chrome == .system)
    }

    @Test("each appearance is the map view's override and the color scheme of what is drawn over it")
    func bridges() {
        #expect(MapChrome.light.interfaceStyle == .light)
        #expect(MapChrome.dark.interfaceStyle == .dark)
        #expect(MapChrome.system.interfaceStyle == .unspecified)
        #expect(MapChrome.light.colorScheme == .light)
        #expect(MapChrome.dark.colorScheme == .dark)
        #expect(MapChrome.system.colorScheme == nil)
    }

    @Test("only Apple's maps are dark because the phone is", arguments: [ColorScheme.light, .dark])
    func darkness(phone: ColorScheme) {
        #expect(!MapChrome.light.isDark(onPhone: phone))
        #expect(MapChrome.dark.isDark(onPhone: phone))
        #expect(MapChrome.system.isDark(onPhone: phone) == (phone == .dark))
    }
}
