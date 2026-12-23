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
        #expect(raster.urlTemplate == TileProvider.openStreetMap.urlTemplate)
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

    /// The credits an ``ActiveTileSource`` reports are the provider's own, and
    /// they are what ``MapAttributionView`` draws on the map. Projected rather
    /// than stored — a source built before a catalog change must not go on
    /// crediting the wrong party.
    @Test("an active source carries its provider's credits", arguments: Fixture.rasterProviders)
    func sourceAttributionMatchesProvider(provider: TileProvider) {
        let source = ActiveTileSource(
            providerID: provider.id,
            urlTemplate: "https://example.invalid/{z}/{x}/{y}.png",
            maximumZ: provider.maximumZ
        )
        #expect(source.attribution == provider.attribution)
    }

    /// An unknown id resolves to the default provider, so a source restored
    /// from an older install credits OpenStreetMap rather than nobody.
    @Test("an unknown source still credits somebody")
    func unknownSourceStillAttributes() {
        let source = ActiveTileSource(
            providerID: "not-a-provider",
            urlTemplate: "https://example.invalid/{z}/{x}/{y}.png",
            maximumZ: 18
        )
        #expect(source.attribution == TileProvider.default.attribution)
        #expect(source.attribution.hasLinks)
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

    /// The half of the description only a real tile source has. Split from the
    /// check above because the system base map has no template to fill and no
    /// zoom ceiling to respect — it installs no overlay at all.
    @Test("every raster source has a usable template", arguments: Fixture.rasterProviders)
    func rasterCatalogIsComplete(provider: TileProvider) {
        #expect(provider.maximumZ > 0)
        #expect(provider.urlTemplate.contains("{z}"))
        #expect(provider.urlTemplate.contains("{x}"))
        #expect(provider.urlTemplate.contains("{y}"))
        #expect(provider.urlTemplate.hasPrefix("https://"))
        #expect(!provider.urlTemplate.contains("{key}"), "every map is the app's own or needs no key")
    }

    /// The whole point of the option: nothing about it can reach the network.
    /// A template would be enough to build an overlay from by accident, and an
    /// overlay is what fetches, caches and auto-saves — so the absence of one
    /// is the mechanism, not a detail of it.
    @Test(
        "a system base map fetches nothing",
        arguments: [TileProvider.appleMaps, .appleSatellite]
    )
    func systemBaseMapHasNoTilePipeline(apple: TileProvider) throws {
        #expect(apple.usesSystemBaseMap)
        #expect(apple.urlTemplate.isEmpty)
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
        #expect(provider.renderedBase.tileSource != nil)
        #expect(provider.renderedBase.tileSource?.providerID == provider.id)
        #expect(provider.renderedBase.tileSource == ActiveTileSource(provider))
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
        #expect(dark.maximumZ == TileProvider.openStreetMap.maximumZ)
        #expect(dark.vectorPalette == .dark)
        #expect(TileProvider.provider(id: "osm_dark") == dark)
        // Its template is never asked, and could reach nobody's server but
        // the app's own if it were.
        #expect(dark.urlTemplate.hasPrefix(VectorTileArchives.server.absoluteString))
        #expect(dark.urlTemplate != TileProvider.openStreetMap.urlTemplate)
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

    /// A resolved source is what the map compares to decide whether to
    /// rebuild its overlay; two identical selections must not look different.
    @Test("resolved sources compare by value")
    func activeSourceEquality() {
        func source(for provider: TileProvider) -> ActiveTileSource {
            ActiveTileSource(
                providerID: provider.id,
                urlTemplate: provider.urlTemplate,
                maximumZ: provider.maximumZ
            )
        }
        let osmSource = source(for: .openStreetMap)
        #expect(osmSource == source(for: .openStreetMap))
        #expect(source(for: .openStreetMap) != source(for: .openStreetMapRaster))
    }

    /// Filling a template has to produce a URL that actually parses, and leave no
    /// placeholder behind, since one ``TileProvider/url(template:z:x:y:)``
    /// was never taught would ask the host for a tile the map never draws.
    @Test("a filled template produces a usable tile URL", arguments: Fixture.rasterProviders)
    func tileURLs(provider: TileProvider) throws {
        let url = try #require(TileProvider.url(template: provider.urlTemplate, z: 14, x: 8723, y: 5685))
        let filled = try #require(url.absoluteString.removingPercentEncoding)
        #expect(filled.contains("14"))
        #expect(filled.contains("8723"))
        #expect(filled.contains("5685"))
        #expect(url.host() != nil)
        #expect(!filled.contains("{") && !filled.contains("}"), "\(filled) keeps a placeholder")
    }
}
