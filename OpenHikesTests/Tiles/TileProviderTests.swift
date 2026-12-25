//
//  TileProviderTests.swift
//  OpenHikesTests
//
//  The catalog of maps: what each one is drawn from, who it credits, and the
//  ids that stored choices, tile keys and tile files all carry.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Tile providers")
struct TileProviderTests {
    /// The comparison card is the OSMF's own map, its raster tiles alone,
    /// under an id of its own, so a drawn tile and a raster one never share
    /// a key or a cached file.
    @Test("the openstreetmap.org card draws the OSMF's raster tiles under its own id")
    func rasterComparisonCard() {
        let raster = TileProvider.openStreetMapRaster
        #expect(!raster.isDrawnFromVectorTiles)
        #expect(!TileProvider.vectorProviderIDs.contains(raster.id))
        #expect(raster.attribution.credits == [.openStreetMap])
        #expect(TileProvider.all.firstIndex(of: raster) == 6, "after Apple's maps")
    }

    /// Every entry has to carry its attribution — it's displayed wherever the
    /// map is, and every source requires it, Apple's included.
    @Test("every provider is fully described", arguments: TileProvider.all)
    func catalogIsComplete(provider: TileProvider) {
        #expect(!provider.id.isEmpty)
        #expect(!provider.name.isEmpty)
        #expect(!provider.summary.isEmpty)
        #expect(!provider.attribution.credits.isEmpty)
        #expect(!provider.attribution.plainText.isEmpty)
    }

    /// OpenStreetMap requires a *working link*, not just the words. Apple's is
    /// the exception: MapKit draws its own Legal link and the app must not
    /// duplicate it.
    @Test("every raster source's attribution links out", arguments: Fixture.rasterProviders)
    func attributionLinksOut(provider: TileProvider) {
        #expect(provider.attribution.hasLinks)
        for credit in provider.attribution.credits {
            #expect(credit.url?.scheme == "https")
        }
    }

    /// The two maps in OpenStreetMap's own colors share an address, so a
    /// deadline the server names for one holds for both. A `nil` is what keeps
    /// every other map's requests off that server.
    @Test("only the maps in OpenStreetMap's colors have a raster tile", arguments: TileProvider.all)
    func rasterAddress(provider: TileProvider) {
        let isInItsColors = provider == .openStreetMap || provider == .openStreetMapRaster
        #expect(TileProvider.rasterURL(forKey: "\(provider.id)/14/8723/5685")?.absoluteString
            == (isInItsColors ? "https://tile.openstreetmap.org/14/8723/5685.png" : nil))
    }

    @Test("a retired map's tile, and a key that names no tile, have no raster tile", arguments: [
        "stadia_outdoors/14/8723/5685", "stadia_stamen_terrain/14/8723/5685", "thunderforest_outdoors/14/8723/5685",
        "/14/8723/5685", "14/8723/5685", "osm/14/8723", "osm/14/8723/", "not a key",
    ])
    func noRasterAddress(key: String) {
        #expect(TileProvider.rasterURL(forKey: key) == nil)
    }

    /// The whole point of the option: nothing about it can reach the network.
    /// An overlay is what fetches, caches and auto-saves, so the absence of one
    /// is the mechanism, not a detail of it.
    @Test(
        "a system base map fetches nothing",
        arguments: [TileProvider.appleMaps, .appleSatellite]
    )
    func systemBaseMapHasNoTilePipeline(apple: TileProvider) throws {
        #expect(apple.usesSystemBaseMap)
        #expect(apple.renderedBase.tileSource == nil)
        let style = try #require(apple.systemStyle)
        #expect(apple.renderedBase == .system(style))
        #expect(apple.renderedBase.chrome == .system)
        #expect(!Fixture.rasterProviders.contains(apple))
    }

    /// Each of Apple's entries draws its own map: two entries that asked for
    /// the same one would be a choice that changed nothing.
    @Test("the two Apple entries draw the standard and the satellite map")
    func systemBaseMapStyles() {
        #expect(TileProvider.appleMaps.systemStyle == .standard)
        #expect(TileProvider.appleSatellite.systemStyle == .hybrid)
        #expect(TileProvider.all.compactMap(\.systemStyle) == [.standard, .hybrid])
    }

    /// Every real tile source still resolves to something the map can draw —
    /// the `nil` above has exactly one origin.
    @Test("only the system base maps have no rendered source", arguments: Fixture.rasterProviders)
    func rasterSourcesRender(provider: TileProvider) {
        #expect(provider.systemStyle == nil)
        #expect(provider.renderedBase.tileSource == provider)
        #expect(provider.renderedBase.chrome != .system, "a tile map's controls never follow the phone")
    }

    /// The OpenHikes map in dark colors is the second choice, beside the map
    /// it is the night's half of, and its id is a storage contract: the
    /// stored choice, its tiles' keys and their files all carry it. A build
    /// from before it existed reads the id as the default, the same map by
    /// day.
    @Test("OpenHikes Dark is the second choice, under a stable id")
    func darkMapPlacement() {
        let dark = TileProvider.openHikesDark
        #expect(dark.id == "osm_dark")
        #expect(TileProvider.all.firstIndex(of: dark) == 1)
        #expect(dark.attribution == TileProvider.openStreetMap.attribution)
        #expect(dark.vectorPalette == .dark)
        #expect(TileProvider.provider(id: "osm_dark") == dark)
    }

    /// Their position is a product decision — the cheapest map sits directly
    /// under the app's own rather than at the bottom of the list — and its id
    /// is a storage contract, like every other one here.
    ///
    /// The satellite map sits beside it as the other free Apple map, and a
    /// build from before it existed reads its id as the default, which is a
    /// working map rather than a blank one.
    @Test("the system base maps follow the four OpenHikes maps, under stable ids")
    func systemBaseMapPlacement() {
        #expect(TileProvider.appleMaps.id == "apple_maps")
        #expect(TileProvider.appleSatellite.id == "apple_satellite")
        #expect(TileProvider.all.count >= 6)
        #expect(TileProvider.all[4].id == TileProvider.appleMaps.id)
        #expect(TileProvider.all[5].id == TileProvider.appleSatellite.id)
        #expect(TileProvider.all.first?.id == TileProvider.default.id)
        #expect(TileProvider.provider(id: "apple_satellite") == .appleSatellite)
    }

    /// Apple's own map works offline where the system has cached it; imagery
    /// does not, and there is no public way to download it. The summary is
    /// the one place the picker says so.
    @Test("the satellite summary says it needs a connection")
    func satelliteSummaryWarnsOffline() {
        #expect(TileProvider.appleSatellite.summary.contains("connection"))
        #expect(!TileProvider.appleSatellite.summary.contains("least battery"))
    }

    /// Cache keys are namespaced by provider id, so a duplicate id would make
    /// two sources share saved tiles and render a mixed map.
    @Test("provider ids are unique")
    func idsAreUnique() {
        #expect(Set(TileProvider.all.map(\.id)).count == TileProvider.all.count)
    }

    /// The three commercial maps earlier builds had are among them: a device
    /// that had one chosen draws the default rather than a blank map.
    @Test("an unknown, missing or retired provider id falls back to the default", arguments: [
        nil, "", "not-a-provider", "stadia_outdoors", "stadia_stamen_terrain", "thunderforest_outdoors",
    ])
    func unknownIdFallsBack(id: String?) {
        #expect(TileProvider.provider(id: id) == .default)
    }

    /// Each of these is written in one place and read in another, by name —
    /// pinning the strings is what stops a rename on one side from silently
    /// resetting a user's choice.
    @Test("persisted setting keys are stable")
    func settingsKeys() {
        #expect(SettingsKey.tileProviderID == "settings.tileProviderID")
        #expect(SettingsSwitch.backgroundTracking.key == "settings.backgroundTrackingEnabled")
        #expect(SettingsKey.lastSelectedHikeID == "selection.lastHikeID")
    }

    /// The map compares bases to decide whether to rebuild its overlay, which
    /// loads every tile on screen again. Two maps that compared equal would
    /// leave the first on screen.
    @Test("a map's base equals itself, read afresh, and no other map's", arguments: TileProvider.all)
    func basesTellMapsApart(provider: TileProvider) {
        let same = TileProvider.all.filter { $0.renderedBase == provider.renderedBase }
        #expect(same.map(\.id) == [provider.id])
        #expect(TileProvider.provider(id: provider.id).renderedBase == provider.renderedBase)
    }
}
