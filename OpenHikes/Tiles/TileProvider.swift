//
//  TileProvider.swift
//  OpenHikes
//
//  The selectable raster tile sources the map can render, plus the two entries
//  that render none of them and leave MapKit's own base map in place. The
//  settings keys that persist the user's choice live in
//  `App/Configuration/SettingsKey.swift`.
//

import Algorithms
import Foundation

/// A raster tile source the map can render. Add new sources to ``all``.
///
/// `nonisolated` as a whole: the tile-loading code that reads a provider's
/// template and zoom ceiling runs off the main actor, and a pure value type
/// has nothing for an actor to protect.
nonisolated struct TileProvider: Identifiable, Hashable, Sendable {
    let id: String
    /// The name *Map Modes* shows. Worded through the String Catalog like the
    /// rest of the sheet, product names included, so a translation sees each
    /// one and can keep it (#1028).
    let name: String
    /// One-line description shown under the cards on *Map Modes*.
    let summary: String
    /// URL template with `{z}/{x}/{y}` and an optional `{key}` placeholder.
    ///
    /// For a provider with a ``vectorSource`` this is the fallback: what a
    /// tile is fetched from when the tile server cannot draw it.
    let urlTemplate: String
    /// Highest real zoom level the source serves. Deeper zooms are overzoomed.
    let maximumZ: Int
    /// Required credits, shown wherever the source is displayed. Every link
    /// here is a term of use rather than a convenience — see ``TileAttribution``.
    let attribution: TileAttribution
    /// Whether the provider's usage policy permits pre-downloading tiles for offline use.
    let supportsBulkDownload: Bool
    /// The device-wide ceiling this provider's *durably* stored tiles count
    /// against, where its terms impose one. `nil` means the provider sets no
    /// such limit.
    ///
    /// Not a storage preference. Stadia's terms permit offline caching only
    /// "not to exceed 100MB cached at a time per device", so this is the same
    /// kind of promise ``supportsBulkDownload`` is: exceeding it is a licensing
    /// problem, not a full disk. Enforced by ``TileCache`` at every durable
    /// write, because that is the one place both write paths meet.
    ///
    /// A quota rather than a figure because the limit is the licence
    /// holder's, not the style's: every Stadia style shares one 100 MB, so
    /// two entries carrying ``DurableTileQuota/stadia`` are counted together.
    let durableQuota: DurableTileQuota?
    /// Whether selecting this source requires the paid Pro unlock.
    ///
    /// The app is usable, and fully offline-capable, without ever paying:
    /// the OpenHikes map, openstreetmap.org's and Apple's carry no flag here.
    /// What the unlock buys is access to the commercial sources, whose own
    /// plans the app pays for per tile served, and the two dark OpenHikes
    /// maps, ``openHikesDark`` and ``openHikesTerrainDark``, by the owner's
    /// decision.
    let requiresPaidAccess: Bool
    /// `Secrets.plist` key holding this provider's API key, for providers that need one. `nil` if keyless.
    let apiKeyPlistKey: String?
    /// Which of MapKit's own maps this entry draws, or `nil` for a raster
    /// tile source.
    ///
    /// Such an entry isn't a tile source at all — it has no template, no zoom
    /// ceiling and nothing to fetch — but it is still a *choice of map*, so it
    /// lives in the same catalog the settings screen lists and the same
    /// `UserDefaults` key it persists. Everything downstream reads this rather
    /// than testing the id: it decides whether an overlay is installed
    /// (``TileProvider/renderedBase``), whether auto-save runs, whether the
    /// offline controls are offered at all, and which configuration the map
    /// is given in place of an overlay.
    let systemStyle: SystemMapStyle?
    /// The archive on the OpenHikes tile server this provider's tiles are
    /// drawn from, or `nil` for one whose tiles come from ``urlTemplate``
    /// alone. See `VectorTileClient` for when the template still answers.
    let vectorSource: VectorTileSource?
    /// The colors a provider with a ``vectorSource`` is drawn in:
    /// OpenStreetMap Carto's own, or another map's. Two providers can share
    /// an archive, and the downloaded countries with it, and differ only
    /// here or in their ``relief``: the data is fetched and kept once, and
    /// each draws its own pictures of it under its own id.
    var vectorPalette: VectorTilePalette = .carto
    /// How a provider with a ``vectorSource`` draws the relief of its
    /// ground, from the elevation squares (`ReliefSquares`), or `nil` for a
    /// map that draws none.
    var relief: VectorTileRelief.Style?

    /// Whether this entry draws MapKit's own base map instead of raster tiles.
    var usesSystemBaseMap: Bool { systemStyle != nil }

    /// Whether ``urlTemplate``'s tiles can stand in for a tile the tile
    /// server could not draw: only where they are the same map. The raster
    /// tiles behind the OpenHikes map are OpenStreetMap Carto's, so they
    /// stand in for a tile drawn in Carto's colors and for no other. A light
    /// tile among dark ones would be filed for a week as one of them.
    var fallsBackToRasterTiles: Bool { vectorPalette.isCarto }

    /// The template with `{key}` replaced by `apiKey`. Keyless providers ignore it.
    func resolvedTemplate(apiKey: String) -> String {
        urlTemplate.replacingOccurrences(of: "{key}", with: apiKey)
    }

    /// The URL of one tile under `template`, its `{z}`, `{x}` and `{y}`
    /// filled, or `nil` when the result does not parse.
    ///
    /// The one place a template's tile placeholders are filled, for the
    /// previews on *Map Modes* and for downloads alike, so the two can only
    /// ask for the same URL. A placeholder a template gains is taught here.
    static func url(template: String, z: Int, x: Int, y: Int) -> URL? {
        let filled = template
            .replacingOccurrences(of: "{z}", with: String(z))
            .replacingOccurrences(of: "{x}", with: String(x))
            .replacingOccurrences(of: "{y}", with: String(y))
        return URL(string: filled)
    }

    /// The ceiling ``durableQuota`` sets, for the places that only need the
    /// figure.
    var durableByteLimit: Int64? {
        durableQuota?.byteLimit
    }

    /// Whether this source can actually load tiles given the key resolved for
    /// it. Keyless providers always can; a key-gated one without a key renders
    /// nothing but 401s, so selecting it would leave the map blank forever.
    ///
    /// Pure, and takes the key rather than looking it up, so the rule is
    /// testable without a bundle to read it from — see ``Secrets/canLoadTiles(_:)``
    /// for the lookup that feeds it.
    func isUsable(withKey apiKey: String?) -> Bool {
        apiKeyPlistKey == nil || apiKey?.isEmpty == false
    }
}

/// A ceiling on durably stored tiles that one licence sets for the device,
/// across every style it covers.
///
/// `nonisolated` for the same reason ``TileProvider`` is: the cache that
/// enforces it runs off the main actor.
nonisolated struct DurableTileQuota: Hashable, Sendable {
    /// What the running totals are kept under. Shared by every provider the
    /// licence covers, which is what makes their tiles count together.
    let id: String
    /// Whose licence sets the ceiling, as the messages about it name them.
    let holder: String
    let byteLimit: Int64

    /// Stadia's terms of service, §8.4: bulk downloading is prohibited "except
    /// for the purpose of caching small amounts of data for offline use in a
    /// mobile application, **not to exceed 100MB cached at a time per device**".
    ///
    /// Device-wide and licence-wide — not per hike, and not per style — which
    /// is why it is enforced against a running total of everything any Stadia
    /// style has durably on disk rather than against any one download.
    static let stadia = Self(
        id: "stadia",
        holder: String(localized: "Stadia Maps", comment: "The company whose license limits saved map tiles"),
        byteLimit: 100 * 1024 * 1024
    )

    /// The catalog entries that count against this quota, in display order.
    var providers: [TileProvider] {
        TileProvider.all.filter { $0.durableQuota == self }
    }

    /// Every quota the catalog uses, each once however many styles share it,
    /// in the order its first style is listed.
    static var all: [Self] {
        Array(TileProvider.all.compactMap(\.durableQuota).uniqued())
    }
}

nonisolated extension TileProvider {
    /// The figure ``DurableTileQuota/stadia`` sets, under the name the tests
    /// that shrink it reason from.
    static var stadiaDurableByteLimit: Int64 { DurableTileQuota.stadia.byteLimit }
}

nonisolated extension TileProvider {
    private static let osmMaximumZ = 19
    private static let thunderforestMaximumZ = 22

    /// The current default: OpenStreetMap's data, drawn on the device from the
    /// OpenHikes tile server's vector tiles (#1481), with the OSMF's standard
    /// raster tiles as the fallback wherever that server cannot answer. The
    /// id and the cache keys are the raster style's, so saved coverage keeps
    /// answering and the choice persisted in settings stays this entry.
    ///
    /// Named for who draws it: the OpenStreetMap Foundation asks that a map
    /// drawn by someone else from its data not go by its name, which belongs
    /// to ``openStreetMapRaster``, the map its own servers draw.
    static let openStreetMap = TileProvider(
        id: "osm",
        name: String(
            localized: "OpenHikes",
            comment: "The name of a map style on Map Modes: OpenStreetMap's data, drawn by OpenHikes"
        ),
        summary: String(localized: """
            OpenStreetMap’s data, drawn by OpenHikes. Countries can be downloaded for \
            offline use.
            """),
        urlTemplate: "https://tile.openstreetmap.org/{z}/{x}/{y}.png",
        maximumZ: osmMaximumZ,
        attribution: TileAttribution([.openStreetMap, .esaWorldCover]),
        supportsBulkDownload: false,
        durableQuota: nil,
        requiresPaidAccess: false,
        apiKeyPlistKey: nil,
        systemStyle: nil,
        vectorSource: .openHikesPlanet
    )

    /// The OSMF's raster tiles alone, as ``openStreetMap`` drew before its
    /// vector style (#1481), offered beside it while that style is new so the
    /// two can be compared. Its own id keeps its tiles apart from the drawn
    /// ones in the cache. It goes once the transition is over, and a choice
    /// stored for it then reads as the default.
    static let openStreetMapRaster = TileProvider(
        id: "osm_raster",
        name: String(
            localized: "OpenStreetMap",
            comment: "The name of a map style on Map Modes: the map as OpenStreetMap's own website draws it"
        ),
        summary: String(localized: """
            The map as openstreetmap.org draws it, to compare with the new one. Turn on \
            Auto-Save Tiles in Settings to save the tiles you view for offline use.
            """),
        urlTemplate: "https://tile.openstreetmap.org/{z}/{x}/{y}.png",
        maximumZ: osmMaximumZ,
        attribution: TileAttribution([.openStreetMap]),
        supportsBulkDownload: false,
        durableQuota: nil,
        requiresPaidAccess: false,
        apiKeyPlistKey: nil,
        systemStyle: nil,
        vectorSource: nil
    )

    /// The OpenHikes map in dark colors: the same vector tiles, off the tile
    /// server or out of a downloaded country, drawn in
    /// ``VectorTilePalette/dark``. Second in the list, beside the map it is
    /// the night's half of.
    ///
    /// Behind OpenHikes Pro, by the owner's decision, though nobody bills
    /// for its tiles: it is a style of the free map rather than a source of
    /// its own, so a country downloaded for nothing is drawn on it for a
    /// subscriber, and needs no key, so a build without any can sell it.
    ///
    /// An id of its own, because a tile's key is its provider's and the two
    /// maps' pictures of one tile differ. Nothing else is its own: the
    /// archives, the countries, the language and the redraws when any of
    /// them moves are ``openStreetMap``'s (`VectorTileArchives`).
    ///
    /// No raster tiles stand behind it (``fallsBackToRasterTiles``), so
    /// ``urlTemplate`` is never asked. It names the tile all the same,
    /// because a tile's load is told apart by its address, and names it on
    /// the OpenHikes server so that no mistake could send a request for it
    /// to the OpenStreetMap Foundation's.
    static let openHikesDark = TileProvider(
        id: "osm_dark",
        name: String(
            localized: "OpenHikes Dark",
            comment: "The name of a map style on Map Modes: the OpenHikes map, drawn in dark colors"
        ),
        summary: String(localized: """
            The OpenHikes map in dark colors. Countries you download are drawn on it too.
            """),
        urlTemplate: "https://tiles.openhikes.app/dark/{z}/{x}/{y}.png",
        maximumZ: osmMaximumZ,
        attribution: TileAttribution([.openStreetMap, .esaWorldCover]),
        supportsBulkDownload: false,
        durableQuota: nil,
        requiresPaidAccess: true,
        apiKeyPlistKey: nil,
        systemStyle: nil,
        vectorSource: .openHikesPlanet,
        vectorPalette: .dark
    )

    /// The OpenHikes map with its relief: the same vector tiles, off the
    /// tile server or out of a downloaded country, with the light and
    /// shadow of the ground drawn into them and the lines of equal height
    /// over that, both worked out on the device from the elevation squares
    /// (`ReliefShading`, `ReliefContours`), in a palette whose ground is
    /// pale enough to show them (``VectorTilePalette/terrain``).
    ///
    /// The map to tilt: MapKit drapes a tile over its terrain and lights
    /// nothing on it (`MapCoordinator+TerrainUnderTiles.swift`), so a
    /// mountain reads as one only where its shading is in the tile.
    ///
    /// Free, as the map it is a drawing of and the heights it is shaded
    /// from are.
    ///
    /// An id of its own, and no raster tiles behind it, for the reasons
    /// ``openHikesDark`` has both. Its heights are credited beside the map's
    /// data, in the licensor's words wherever there is room for them
    /// (`ElevationCredit`).
    static let openHikesTerrain = TileProvider(
        id: "osm_terrain",
        name: String(
            localized: "OpenHikes Terrain",
            comment: "The name of a map style on Map Modes: the OpenHikes map, with shaded relief and contour lines"
        ),
        summary: String(localized: """
            The OpenHikes map with shaded hills and contour lines. Countries you download are \
            drawn on it too.
            """),
        urlTemplate: "https://tiles.openhikes.app/terrain/{z}/{x}/{y}.png",
        maximumZ: osmMaximumZ,
        attribution: TileAttribution([.openStreetMap, .esaWorldCover, .copernicus]),
        supportsBulkDownload: false,
        durableQuota: nil,
        requiresPaidAccess: false,
        apiKeyPlistKey: nil,
        systemStyle: nil,
        vectorSource: .openHikesPlanet,
        vectorPalette: .terrain,
        relief: .light
    )

    /// OpenHikes Terrain in dark colors: the dark map's drawing
    /// (``VectorTilePalette/dark``) with the relief of its ground lit for a
    /// dark page (``VectorTileRelief/Style/dark``), its light and shadow
    /// and its lines of equal height worked out on the device as
    /// ``openHikesTerrain``'s are. Fourth in the list, beside the map it is
    /// the night's half of.
    ///
    /// Behind OpenHikes Pro, by the owner's decision, as ``openHikesDark``
    /// is: it is that map and more, so free it would be the way round the
    /// other's lock. Nobody bills for its tiles or its heights, a country
    /// downloaded for nothing is drawn on it for a subscriber, and it
    /// needs no key.
    ///
    /// An id of its own, and no raster tiles behind it, for the reasons
    /// ``openHikesDark`` has both. Its palette is that map's, so on level
    /// ground the two draw one picture, each under its own keys.
    static let openHikesTerrainDark = TileProvider(
        id: "osm_terrain_dark",
        name: String(
            localized: "OpenHikes Terrain Dark",
            comment: "The name of a map style on Map Modes: OpenHikes Terrain, drawn in dark colors"
        ),
        summary: String(localized: """
            The OpenHikes map in dark colors, with shaded hills and contour lines. Countries you \
            download are drawn on it too.
            """),
        urlTemplate: "https://tiles.openhikes.app/terrain-dark/{z}/{x}/{y}.png",
        maximumZ: osmMaximumZ,
        attribution: TileAttribution([.openStreetMap, .esaWorldCover, .copernicus]),
        supportsBulkDownload: false,
        durableQuota: nil,
        requiresPaidAccess: true,
        apiKeyPlistKey: nil,
        systemStyle: nil,
        vectorSource: .openHikesPlanet,
        vectorPalette: .dark,
        relief: .dark
    )

    /// MapKit's own base map: no raster tiles, and therefore no tile pipeline.
    ///
    /// Ahead of the commercial maps rather than last because it is the
    /// cheapest thing the app can draw, not a fallback. Nothing is fetched,
    /// nothing is written to disk, nothing is auto-saved and nothing can be
    /// bulk-downloaded — the map data is already on the device, served by the
    /// system's own cache. It is the option to pick when battery and data
    /// matter more than a topographic rendering, and the only one whose
    /// entire storage cost is zero.
    ///
    /// `maximumZ` is 0 because it is meaningless here: MapKit chooses its own
    /// levels of detail, and no code path reads this value for a provider that
    /// installs no overlay.
    static let appleMaps = TileProvider(
        id: "apple_maps",
        name: String(localized: "Apple Maps", comment: "The name of a map style on Map Modes"),
        summary: String(localized: """
            The system’s built-in map. Uses the least battery and data, but OpenHikes \
            can’t save it for offline use.
            """),
        urlTemplate: "",
        maximumZ: 0,
        attribution: TileAttribution([.apple]),
        supportsBulkDownload: false,
        durableQuota: nil,
        requiresPaidAccess: false,
        apiKeyPlistKey: nil,
        systemStyle: .standard,
        vectorSource: nil
    )

    /// Apple's satellite imagery, with its road, place and peak labels drawn
    /// over it: what MapKit calls the hybrid map.
    ///
    /// Imagery shows what a topographic map reduces to contour lines — forest
    /// edges, clearings, scree, bare rock — which is what a hiker finds their
    /// way by on the ground.
    ///
    /// Free for the reason ``appleMaps`` is: the commercial sources behind
    /// ``requiresPaidAccess`` bill per tile served, and this draws no tile of
    /// anybody's. Nothing is fetched, cached or auto-saved by the app.
    /// Unlike ``appleMaps``, though, it is not cheap to look at and it is not
    /// there offline: MapKit streams the imagery itself and offers no public
    /// way to download it, so the summary says it needs a connection rather
    /// than borrowing Apple Maps' "least battery and data" wording.
    static let appleSatellite = TileProvider(
        id: "apple_satellite",
        name: String(localized: "Apple Satellite", comment: "The name of a map style on Map Modes"),
        summary: String(localized: """
            Satellite imagery with road and place names. Needs a connection, and can’t be \
            saved for offline use.
            """),
        urlTemplate: "",
        maximumZ: 0,
        attribution: TileAttribution([.apple]),
        supportsBulkDownload: false,
        durableQuota: nil,
        requiresPaidAccess: false,
        apiKeyPlistKey: nil,
        systemStyle: .hybrid,
        vectorSource: nil
    )

    private static let stadiaMaximumZ = 20

    /// A topographic source tuned for hiking that permits offline downloads,
    /// within the 100 MB per-device ceiling its terms set.
    static let stadiaOutdoors = TileProvider(
        id: "stadia_outdoors",
        name: String(localized: "Stadia Outdoors", comment: "The name of a map style on Map Modes"),
        summary: String(localized: """
            Topographic hiking map with contour lines and trails. Routes can be downloaded \
            for offline use.
            """),
        urlTemplate: "https://tiles.stadiamaps.com/tiles/outdoors/{z}/{x}/{y}.png?api_key={key}",
        maximumZ: stadiaMaximumZ,
        attribution: TileAttribution([.stadiaMaps, .openMapTiles, .openStreetMap]),
        supportsBulkDownload: true,
        durableQuota: .stadia,
        requiresPaidAccess: true,
        apiKeyPlistKey: "StadiaAPIKey",
        systemStyle: nil,
        vectorSource: nil
    )

    /// Stamen Design's terrain style, served by Stadia: hillshading in natural
    /// colours, a softer page than ``stadiaOutdoors``.
    ///
    /// The same key, the same terms and the same offline permission as
    /// Outdoors — and therefore the same 100 MB. Stadia's ceiling is one
    /// figure for every Stadia tile on the device, so this entry shares
    /// ``DurableTileQuota/stadia`` rather than bringing a second hundred
    /// megabytes with it. Stamen styles add Stamen Design to the credits
    /// Stadia's attribution page requires, ahead of OpenMapTiles.
    static let stamenTerrain = TileProvider(
        id: "stadia_stamen_terrain",
        name: String(localized: "Stamen Terrain", comment: "The name of a map style on Map Modes"),
        summary: String(localized: "Hillshaded terrain in natural colors. Routes can be downloaded for offline use."),
        urlTemplate: "https://tiles.stadiamaps.com/tiles/stamen_terrain/{z}/{x}/{y}.png?api_key={key}",
        maximumZ: stadiaMaximumZ,
        attribution: TileAttribution([.stadiaMaps, .stamenDesign, .openMapTiles, .openStreetMap]),
        supportsBulkDownload: true,
        durableQuota: .stadia,
        requiresPaidAccess: true,
        apiKeyPlistKey: "StadiaAPIKey",
        systemStyle: nil,
        vectorSource: nil
    )

    /// A hiking-focused source with deep native zoom, so close-in views stay sharp.
    ///
    /// Bulk download is off, and that is a licensing fact rather than a missing
    /// feature: Thunderforest's terms open with "Absolutely no bulk-downloading
    /// scraping, pre-downloading, pre-caching or anything similar without an
    /// appropriate plan", and reserve prefetching for their Small Business plan
    /// and above. The same terms do allow what auto-save does — "Tiles may be
    /// cached in-browser and on-device for offline use" — so browsing a route
    /// still builds offline coverage for it, exactly as OpenStreetMap does.
    /// Restoring the flag means buying that plan first.
    static let thunderforestOutdoors = TileProvider(
        id: "thunderforest_outdoors",
        name: String(localized: "Thunderforest Outdoors", comment: "The name of a map style on Map Modes"),
        summary: String(localized: """
            Topographic map with sharp close-up detail. Turn on Auto-Save Tiles in Settings \
            to save the tiles you view for offline use.
            """),
        urlTemplate: "https://tile.thunderforest.com/outdoors/{z}/{x}/{y}.png?apikey={key}",
        maximumZ: thunderforestMaximumZ,
        attribution: TileAttribution([.thunderforest, .openStreetMapData]),
        supportsBulkDownload: false,
        durableQuota: nil,
        requiresPaidAccess: true,
        apiKeyPlistKey: "ThunderforestAPIKey",
        systemStyle: nil,
        vectorSource: nil
    )

    /// All selectable providers, in display order.
    static let all: [TileProvider] = [
        openStreetMap, openHikesDark, openHikesTerrain, openHikesTerrainDark, appleMaps, appleSatellite,
        openStreetMapRaster, stadiaOutdoors, stamenTerrain, thunderforestOutdoors,
    ]

    /// The entries that actually fetch raster tiles — ``all`` minus both
    /// entries that draw through the system base map.
    ///
    /// A view, not a chokepoint: today only the tests take it. Production code
    /// that reasons about cache keys and download ceilings still filters
    /// ``all`` itself — see `TileCache+DurableQuota.swift`. Routing those
    /// through here would be worth doing and is a change to production
    /// behaviour, not a rename, so until it happens do not read this as the
    /// single definition its name suggests.
    static let rasterSources: [TileProvider] = all.filter { !$0.usesSystemBaseMap }

    /// The vector source of every provider that has one, by provider id: what
    /// ``TileCache/shared`` draws from before it fetches a raster tile.
    static let vectorSources: [String: VectorTileSource] = Dictionary(
        uniqueKeysWithValues: all.compactMap { provider in provider.vectorSource.map { (provider.id, $0) } }
    )

    /// The palette of every provider drawn in one that is not Carto's, by
    /// provider id.
    private static let ownPalettes: [String: VectorTilePalette] = Dictionary(
        uniqueKeysWithValues: all.filter { !$0.vectorPalette.isCarto }.map { ($0.id, $0.vectorPalette) }
    )

    /// The colors the provider with `id` is drawn in from vector tiles:
    /// Carto's, for every id but a map's with a palette of its own. What a
    /// drawing asks with the id out of a tile's key.
    static func vectorPalette(forProviderID id: String) -> VectorTilePalette {
        ownPalettes[id] ?? .carto
    }

    /// How every provider that draws its relief draws it, by provider id.
    private static let reliefStyles: [String: VectorTileRelief.Style] = Dictionary(
        uniqueKeysWithValues: all.compactMap { provider in provider.relief.map { (provider.id, $0) } }
    )

    /// How the provider with `id` draws the relief of its ground, or `nil`
    /// for one that draws none. What a drawing asks with the id out of a
    /// tile's key.
    static func relief(forProviderID id: String) -> VectorTileRelief.Style? {
        reliefStyles[id]
    }

    /// Whether the tile `key` names may be asked of its provider's raster
    /// template when the tile server draws nothing for it. See
    /// ``fallsBackToRasterTiles``.
    static func fallsBackToRasterTiles(forKey key: String) -> Bool {
        TileCacheKey.named(key).map { vectorPalette(forProviderID: $0.providerID).isCarto } ?? true
    }

    static let `default` = openStreetMap

    /// The provider with `id`, or the default if none matches (e.g. a removed provider).
    static func provider(id: String?) -> TileProvider {
        all.first { $0.id == id } ?? .default
    }
}

/// A ready-to-render tile source: a provider with its API key already resolved.
/// The map compares these to decide when to rebuild its overlay.
struct ActiveTileSource: Equatable {
    let providerID: String
    let urlTemplate: String
    let maximumZ: Int
}

extension ActiveTileSource {
    /// Whether the provider behind this source permits pre-downloading tiles.
    ///
    /// The source deliberately does not store the flag: it is projected from
    /// ``TileProvider/supportsBulkDownload`` on every read, so a source can
    /// never carry a stale `true` for a provider whose policy has since
    /// changed. An unknown `providerID` resolves to the (keyless, download-
    /// forbidding) default, which fails closed.
    var permitsBulkDownload: Bool {
        TileProvider.provider(id: providerID).supportsBulkDownload
    }

    /// The credits this source must display, projected from the catalog for
    /// the same reason ``permitsBulkDownload`` is: a licence term is never
    /// carried in a value that could go stale.
    var attribution: TileAttribution {
        TileProvider.provider(id: providerID).attribution
    }

    /// Resolves `provider`'s bundled key into its URL template. Pair with
    /// ``TileProvider/renderable(id:)`` rather than ``TileProvider/provider(id:)``,
    /// so a key-gated provider with no key can't be built into a source that
    /// only ever 401s.
    ///
    /// Not the entry point for deciding what the map draws: a provider that
    /// uses the system base map has no template to resolve. Go through
    /// ``TileProvider/renderedBase``, which answers ``MapBase/system(_:)``
    /// for it.
    init(_ provider: TileProvider) {
        self.init(
            providerID: provider.id,
            urlTemplate: provider.resolvedTemplate(apiKey: Secrets.apiKey(for: provider) ?? ""),
            maximumZ: provider.maximumZ
        )
    }
}

nonisolated extension TileProvider {
    /// The provider to actually render with for a stored `id`: the stored one,
    /// unless it's key-gated and no key resolves on this build, or it's a paid
    /// source this device isn't entitled to — in either case the (keyless,
    /// free) default.
    ///
    /// *Map Modes* won't let such a provider be *selected* — see `MapStylePicker` —
    /// but a build that once had a `Secrets.plist` can leave the id behind in
    /// `UserDefaults` after the key is gone, and a lapsed subscription (or a
    /// choice synced from a device that still has one) leaves a paid id behind
    /// the same way. A blank map is the worst possible answer to either, so the
    /// fallback lives here rather than at each call site. Everything
    /// user-facing has to agree on one provider — the tiles, the attribution
    /// shown for them, whether a bulk download is even offered.
    ///
    /// The stored id is deliberately *not* rewritten to match. It travels
    /// through iCloud (see ``SyncedSetting``), so overwriting it on an
    /// unentitled device would push that downgrade to the entitled one and
    /// silently undo a choice made there.
    ///
    /// - Parameter entitlement: passed explicitly by tests, which must not
    ///   touch the process-wide value — suites run in parallel and share it.
    static func renderable(
        id: String?,
        entitlement: MapEntitlementState = MapEntitlement.current
    ) -> TileProvider {
        let stored = provider(id: id)
        guard Secrets.canLoadTiles(stored), entitlement.allows(stored) else { return .default }
        return stored
    }

    /// The provider the map is currently drawing with, read from `defaults`.
    ///
    /// The one lookup for callers outside SwiftUI — ``AutoSaveController`` and
    /// ``OpenHikesModel`` — so "which map is selected" is answered the same way
    /// there as it is by the screens reading ``StoredSettings``.
    static func selected(
        in defaults: UserDefaults,
        entitlement: MapEntitlementState = MapEntitlement.current
    ) -> TileProvider {
        renderable(
            id: defaults.string(forKey: SettingsKey.tileProviderID),
            entitlement: entitlement
        )
    }
}

extension TileProvider {
    /// The overlay source to draw this provider with, or `nil` when it draws no
    /// raster tiles at all.
    ///
    /// `nil` is not an error and not a fallback: it is the instruction to leave
    /// MapKit's own base map in place and start none of the tile pipeline. It
    /// is returned instead of an ``ActiveTileSource`` with an empty template so
    /// there is no value in the system that an overlay could be built from by
    /// accident.
    ///
    /// Main-actor, unlike the rest of the catalog: it builds an
    /// ``ActiveTileSource``, and only the views that decide what the map draws
    /// ever need one.
    var renderedSource: ActiveTileSource? {
        usesSystemBaseMap ? nil : ActiveTileSource(self)
    }

    /// What the map draws underneath everything else for this provider: one
    /// of MapKit's own maps, or this provider's tiles.
    var renderedBase: MapBase {
        systemStyle.map(MapBase.system) ?? .tiles(ActiveTileSource(self))
    }
}

/// What the map draws underneath the routes, pins and controls: one of
/// MapKit's own maps, or a raster tile source over it.
///
/// One value rather than an optional tile source beside a style, so there is
/// no way to ask for tiles *and* a satellite map — the overlay replaces
/// MapKit's content, so one of the two would be silently ignored.
enum MapBase: Equatable {
    case system(SystemMapStyle)
    case tiles(ActiveTileSource)

    /// The overlay source, or `nil` when MapKit's own map is drawn.
    var tileSource: ActiveTileSource? {
        guard case let .tiles(source) = self else { return nil }
        return source
    }
}
