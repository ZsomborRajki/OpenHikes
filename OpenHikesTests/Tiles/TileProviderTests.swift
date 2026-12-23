//
//  TileProviderTests.swift
//  OpenHikesTests
//
//  The provider catalog is small, static, and load-bearing in a way that
//  isn't obvious: `supportsBulkDownload` is not a feature flag, it's a
//  promise to the tile host. OpenStreetMap's tile usage policy forbids bulk
//  downloading outright, which is the entire reason the auto-save mechanism
//  exists — so a change that flips that flag is a licensing problem, not a
//  UI one, and it should fail here.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Tile providers")
struct TileProviderTests {
    /// The one invariant with consequences outside this codebase.
    @Test("OpenStreetMap is never bulk-downloadable")
    func osmForbidsBulkDownload() {
        #expect(TileProvider.openStreetMap.supportsBulkDownload == false)
        #expect(TileProvider.openStreetMapRaster.supportsBulkDownload == false)
        #expect(TileProvider.default.id == TileProvider.openStreetMap.id)
    }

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
        #expect(TileCache.providerID(forDiskName: "osm_raster_14_1_2_2x") == raster.id)
        #expect(TileCache.providerID(forDiskName: "osm_14_1_2_2x") == TileProvider.openStreetMap.id)
        #expect(TileProvider.all.firstIndex(of: raster) == 6, "after Apple's maps, before the commercial ones")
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

    /// Thunderforest and OpenStreetMap both require *working links*, not just
    /// the words — "Absolutely no bulk-downloading" is not the only clause in
    /// those terms with teeth. Apple's is the exception: MapKit draws its own
    /// Legal link and the app must not duplicate it.
    @Test("every raster source's attribution links out", arguments: Fixture.rasterProviders)
    func attributionLinksOut(provider: TileProvider) {
        #expect(provider.attribution.hasLinks)
        for credit in provider.attribution.credits {
            #expect(credit.url?.scheme == "https")
        }
    }

    /// The commercial sources are paid, and so are the two dark OpenHikes
    /// maps, by the owner's decision. The other maps that cost nothing to
    /// serve must never become paid. OpenStreetMap in particular: gating it
    /// would put a paid feature on donated infrastructure, which its usage
    /// policy exists to prevent.
    @Test("only the commercial sources and the two dark maps are gated")
    func paidSources() {
        #expect(!TileProvider.openStreetMap.requiresPaidAccess)
        #expect(!TileProvider.openStreetMapRaster.requiresPaidAccess)
        #expect(!TileProvider.appleMaps.requiresPaidAccess)
        #expect(!TileProvider.appleSatellite.requiresPaidAccess)
        #expect(!TileProvider.openHikesTerrain.requiresPaidAccess)
        #expect(TileProvider.openHikesDark.requiresPaidAccess && TileProvider.openHikesTerrainDark.requiresPaidAccess)
        #expect(TileProvider.stadiaOutdoors.requiresPaidAccess)
        #expect(TileProvider.stamenTerrain.requiresPaidAccess)
        #expect(TileProvider.thunderforestOutdoors.requiresPaidAccess)
        #expect(!TileProvider.default.requiresPaidAccess)
    }

    /// Thunderforest's terms forbid "bulk-downloading, scraping,
    /// pre-downloading, pre-caching or anything similar without an appropriate
    /// plan". Like the OpenStreetMap check above, a change that flips this is
    /// a licensing problem rather than a UI one.
    @Test("Thunderforest is never bulk-downloadable")
    func thunderforestForbidsBulkDownload() {
        #expect(!TileProvider.thunderforestOutdoors.supportsBulkDownload)
    }

    /// The copy that depends on which sources these are.
    ///
    /// The paywall header, the Thunderforest feature row, the Subscriptions
    /// section of the terms, the subscription's description in
    /// `OpenHikes.storekit` and the same paragraph in the README all say a
    /// route can be downloaded on Stadia's styles and not on Thunderforest's.
    /// They used to say Pro "saves them to your phone", which sold the wrong
    /// half of the subscription to anybody who bought it for Thunderforest.
    ///
    /// So this is a copy check wearing a data check's clothes: a source added
    /// with `supportsBulkDownload`, or Thunderforest gaining it under a plan
    /// this app moved to, makes five sentences wrong in five files, and none
    /// of those files can notice on their own. App Store Connect carries a
    /// sixth copy that nothing here can read, and it is the one a customer
    /// sees on the subscription page and in Manage Subscriptions — so a change
    /// that reaches this assertion has to reach that field by hand.
    @Test("only Stadia's styles may be downloaded ahead of a walk")
    func onlyStadiaMayBeDownloadedAhead() {
        let downloadable = TileProvider.all.filter(\.supportsBulkDownload)
        #expect(downloadable.map(\.id) == [TileProvider.stadiaOutdoors.id, TileProvider.stamenTerrain.id])
    }

    /// Stadia permits offline caching only up to "100MB cached at a time per
    /// device", and it is the only licence with a ceiling. A limit that grew
    /// past that figure, or spread to a source whose terms don't set one,
    /// would both be wrong — and so would a second Stadia style carrying a
    /// quota of its own, which would let the device hold 100 MB per style.
    @Test("only Stadia caps durable storage, at one 100 MB for all its styles")
    func durableCeilings() {
        // Hoisted rather than written inline: `#expect` decomposes the
        // comparison, and a literal arithmetic chain on the right of one is
        // inferred separately from the `Int64?` on the left — which made this
        // fail while printing two identical numbers.
        let hundredMegabytes: Int64 = 100 * 1024 * 1024
        #expect(DurableTileQuota.stadia.byteLimit == hundredMegabytes)
        #expect(DurableTileQuota.all == [.stadia])
        let stadiaStyles = TileProvider.all.filter { $0.apiKeyPlistKey == "StadiaAPIKey" }
        #expect(stadiaStyles.count >= 2)
        #expect(DurableTileQuota.stadia.providers == stadiaStyles)
        for provider in TileProvider.all where !stadiaStyles.contains(provider) {
            #expect(provider.durableQuota == nil)
        }
    }

    /// Stamen Terrain is Stadia's in every respect that is a term of use: the
    /// key, the paid gate, the offline permission, and the credits — which
    /// for a Stamen style add Stamen Design, in the order Stadia's attribution
    /// page gives.
    @Test("Stamen Terrain is a Stadia style, credited to Stamen Design too")
    func stamenTerrainIsStadia() {
        let terrain = TileProvider.stamenTerrain
        #expect(terrain.id == "stadia_stamen_terrain")
        #expect(terrain.apiKeyPlistKey == TileProvider.stadiaOutdoors.apiKeyPlistKey)
        #expect(terrain.urlTemplate.hasPrefix("https://tiles.stadiamaps.com/tiles/stamen_terrain/"))
        #expect(terrain.durableQuota == TileProvider.stadiaOutdoors.durableQuota)
        #expect(terrain.attribution.credits.map(\.title) == [
            "Stadia Maps", "Stamen Design", "OpenMapTiles", "OpenStreetMap",
        ])
        #expect(terrain.summary != TileProvider.stadiaOutdoors.summary)
        // Listed beside the other Stadia style rather than at the end.
        #expect(
            TileProvider.all.firstIndex(of: terrain)
                == TileProvider.all.firstIndex(of: .stadiaOutdoors).map { $0 + 1 }
        )
    }

    /// A capped provider's download budget has to fit under its ceiling, or
    /// every full download would plan more tiles than it could ever save.
    @Test("a capped provider's tile budget fits its ceiling", arguments: Fixture.rasterProviders)
    func budgetFitsCeiling(provider: TileProvider) {
        let budget = OfflineTileDownloader.tileBudget(forProviderID: provider.id)
        #expect(budget > 0)
        #expect(budget <= OfflineTileDownloader.tileBudget)
        if let limit = provider.durableByteLimit {
            #expect(Int64(budget) * TileCache.estimatedTileBytes <= limit)
        } else {
            #expect(budget == OfflineTileDownloader.tileBudget)
        }
    }

    /// The half of the description only a real tile source has. Split from the
    /// check above because the system base map has no template to fill and no
    /// zoom ceiling to respect — it installs no overlay at all.
    @Test("every raster source has a usable template", arguments: Fixture.rasterProviders)
    func rasterCatalogIsComplete(provider: TileProvider) {
        #expect(provider.maximumZ >= OfflineTileDownloader.minZoom)
        #expect(provider.urlTemplate.contains("{z}"))
        #expect(provider.urlTemplate.contains("{x}"))
        #expect(provider.urlTemplate.contains("{y}"))
        #expect(provider.urlTemplate.hasPrefix("https://"))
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
        #expect(apple.apiKeyPlistKey == nil)
        #expect(!apple.supportsBulkDownload)
        #expect(apple.durableByteLimit == nil)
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
    /// day, and so does a device without OpenHikes Pro.
    @Test("OpenHikes Dark is the second choice, behind Pro and keyless, under a stable id")
    func darkMapPlacement() {
        let dark = TileProvider.openHikesDark
        #expect(dark.id == "osm_dark")
        #expect(TileProvider.all.firstIndex(of: dark) == 1)
        #expect(dark.requiresPaidAccess && dark.apiKeyPlistKey == nil)
        #expect(!dark.supportsBulkDownload && dark.durableQuota == nil)
        #expect(dark.attribution == TileProvider.openStreetMap.attribution)
        #expect(dark.maximumZ == TileProvider.openStreetMap.maximumZ)
        #expect(dark.vectorPalette == .dark)
        #expect(TileProvider.provider(id: "osm_dark") == dark)
        #expect(TileProvider.renderable(id: "osm_dark", entitlement: .entitled) == dark)
        #expect(TileProvider.renderable(id: "osm_dark", entitlement: .notEntitled) == .default)
        #expect(TileCache.providerID(forDiskName: "osm_dark_14_1_2") == dark.id)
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

    /// A provider that needs a key must advertise where its key lives, and a
    /// keyless one must not pretend to have a slot.
    @Test("key-gated providers declare a key, keyless ones don't", arguments: TileProvider.all)
    func keyDeclaration(provider: TileProvider) {
        if provider.urlTemplate.contains("{key}") {
            #expect(provider.apiKeyPlistKey != nil)
        } else {
            #expect(provider.apiKeyPlistKey == nil)
        }
    }

    @Test("an unknown or missing provider id falls back to the default")
    func unknownIdFallsBack() {
        #expect(TileProvider.provider(id: nil).id == TileProvider.default.id)
        #expect(TileProvider.provider(id: "").id == TileProvider.default.id)
        #expect(TileProvider.provider(id: "a_provider_we_removed").id == TileProvider.default.id)
        #expect(TileProvider.provider(id: TileProvider.thunderforestOutdoors.id).id == "thunderforest_outdoors")
    }

    @Test("resolving a template substitutes the key and leaves the tile placeholders alone")
    func resolvedTemplate() {
        let resolved = TileProvider.thunderforestOutdoors.resolvedTemplate(apiKey: "SECRET")
        #expect(resolved.contains("apikey=SECRET"))
        #expect(!resolved.contains("{key}"))
        #expect(resolved.contains("{z}/{x}/{y}"))
    }

    /// A missing key resolves to an empty string rather than leaving `{key}`
    /// in the URL — the request still fails, but as a plain 401/403 rather
    /// than a malformed URL. Reaching this at all now takes a stored id that
    /// outlived its key (see `renderable(id:)`), because Settings won't offer
    /// a key-gated provider with no key in the first place.
    @Test("a missing key leaves an empty parameter, not a literal placeholder")
    func resolvedTemplateWithoutKey() {
        let resolved = TileProvider.stadiaOutdoors.resolvedTemplate(apiKey: "")
        #expect(resolved.hasSuffix("api_key="))
        #expect(!resolved.contains("{key}"))
    }

    // MARK: - Usability

    /// What Settings greys a row out on, and what `renderable(id:)` falls back
    /// on. Keyless providers are usable no matter what they're handed — OSM is
    /// the default, so getting this wrong would make a fresh clone unusable.
    @Test("a keyless provider is usable with or without a key")
    func keylessProviderIsAlwaysUsable() {
        let provider = TileProvider.openStreetMap
        #expect(provider.isUsable(withKey: nil))
        #expect(provider.isUsable(withKey: ""))
        #expect(provider.isUsable(withKey: "SECRET"))
    }

    /// The blank-map case: a key-gated provider with nothing to substitute can
    /// only ever 401, so it isn't offered.
    @Test("a key-gated provider is usable only with a non-empty key", arguments: [
        TileProvider.stadiaOutdoors, TileProvider.stamenTerrain, TileProvider.thunderforestOutdoors
    ])
    func gatedProviderNeedsAKey(provider: TileProvider) {
        #expect(!provider.isUsable(withKey: nil))
        #expect(!provider.isUsable(withKey: ""))
        #expect(provider.isUsable(withKey: "SECRET"))
    }

    /// A build that once had a `Secrets.plist` leaves the chosen id behind in
    /// `UserDefaults` after the key is gone. Rendering that as a blank map is
    /// the worst available answer, so the resolution step falls back instead —
    /// and the fallback has to be a provider that needs no key, or it would
    /// just move the problem.
    ///
    /// Entitled explicitly, like every case in `MapEntitlementTests`: the two
    /// gates in `renderable` are independent, and reading the process-wide one
    /// instead would let an unentitled host keep this green after the key gate
    /// itself had been removed — the fallback would still happen, for the
    /// other reason.
    @Test("a provider that can't load tiles resolves to the default")
    func unusableProviderFallsBack() {
        for provider in TileProvider.all where !Secrets.canLoadTiles(provider) {
            #expect(
                TileProvider.renderable(id: provider.id, entitlement: .entitled).id
                    == TileProvider.default.id,
                "\(provider.name) has no key in this build, so the map must not be asked to draw it"
            )
        }
        #expect(Secrets.canLoadTiles(.default), "the fallback itself must never need a key")
    }

    /// The other half: resolution only ever *substitutes* a provider it can't
    /// draw, never one it can.
    ///
    /// "Can't draw" means both gates, so both are stated: the key is checked
    /// against this build, and the entitlement is passed rather than read. The
    /// process-wide answer is `.notEntitled` for the whole unit run — the app
    /// host stubs it to `AppLaunchEnvironment.grantsPaidMaps`, which only a UI
    /// test can set — so reading it made this case fail on any machine that
    /// has a real `Secrets.plist`, for a reason the assertion isn't about.
    @Test("a usable provider resolves to itself", arguments: TileProvider.all)
    func usableProviderIsKept(provider: TileProvider) {
        guard Secrets.canLoadTiles(provider) else { return }
        #expect(TileProvider.renderable(id: provider.id, entitlement: .entitled).id == provider.id)
    }

    /// Keyless providers ignore whatever they're handed.
    @Test("a keyless provider's template is unaffected by a key")
    func keylessTemplateIgnoresKey() {
        let provider = TileProvider.openStreetMap
        #expect(provider.resolvedTemplate(apiKey: "SECRET") == provider.urlTemplate)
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
                urlTemplate: provider.resolvedTemplate(apiKey: "K"),
                maximumZ: provider.maximumZ
            )
        }
        let osmSource = source(for: .openStreetMap)
        #expect(osmSource == source(for: .openStreetMap))
        #expect(source(for: .openStreetMap) != source(for: .stadiaOutdoors))
    }

    /// Filling a template has to produce a URL that actually parses — the
    /// downloader silently skips any tile whose URL doesn't — and leave no
    /// placeholder behind, since one ``TileProvider/url(template:z:x:y:)``
    /// was never taught would ask the host for a tile the map never draws.
    @Test("a filled template produces a usable tile URL", arguments: Fixture.rasterProviders)
    func tileURLs(provider: TileProvider) throws {
        let template = provider.resolvedTemplate(apiKey: "K")
        let url = try #require(TileProvider.url(template: template, z: 14, x: 8723, y: 5685))
        let filled = try #require(url.absoluteString.removingPercentEncoding)
        #expect(filled.contains("14"))
        #expect(filled.contains("8723"))
        #expect(filled.contains("5685"))
        #expect(url.host() != nil)
        #expect(!filled.contains("{") && !filled.contains("}"), "\(filled) keeps a placeholder")
        #expect(OfflineTileDownloader.Tile(z: 14, x: 8723, y: 5685).url(from: template) == url)
    }

    /// `ActiveTileSource` carries `providerID` but not `supportsBulkDownload`,
    /// so the licensing promise above has to be *recovered* at the boundary
    /// into `OfflineTileDownloader.start(route:source:claim:)` rather than
    /// travelling with the value. ``ActiveTileSource/permitsBulkDownload`` is
    /// that lookup, and the downloader's refusal is pinned in
    /// `OfflineTileDownloaderTests`.
    ///
    /// This pins the projection itself: a source always reports its own
    /// provider's policy. If that stops being true, the enforcement above it
    /// has nowhere left to stand.
    @Test("a tile source can be traced back to its bulk-download policy", arguments: TileProvider.all)
    func policyIsRecoverableFromASource(provider: TileProvider) {
        let source = ActiveTileSource(provider)

        #expect(source.permitsBulkDownload == provider.supportsBulkDownload)
        #expect(
            TileProvider.provider(id: source.providerID).supportsBulkDownload
                == provider.supportsBulkDownload
        )
    }

    /// An unknown id resolves to the default provider, and the default is the
    /// one that forbids bulk downloads — so the failure mode of a source the
    /// catalog no longer recognises is "no download", not "download anyway".
    @Test("an unrecognised provider id resolves to a policy that forbids downloads")
    func unknownProviderFailsClosed() {
        let source = ActiveTileSource(
            providerID: "removed_provider",
            urlTemplate: "https://example.invalid/{z}/{x}/{y}.png",
            maximumZ: 12
        )

        #expect(!source.permitsBulkDownload)
    }
}
