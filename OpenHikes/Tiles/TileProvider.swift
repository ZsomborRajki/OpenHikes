//
//  TileProvider.swift
//  OpenHikes
//
//  The maps the hiker can choose from: tile sources, and two entries that draw
//  none and leave MapKit's own map in place.
//

import Algorithms
import Foundation

/// One choice of map. Add new sources to ``all``. `nonisolated`, because tile
/// loading reads it off the main actor.
nonisolated struct TileProvider: Identifiable, Hashable, Sendable {
    let id: String
    /// The name *Map Modes* shows. Through the String Catalog, product names
    /// included, so a translation can keep each one.
    let name: String
    /// One-line description shown under the cards on *Map Modes*.
    let summary: String
    /// URL template with `{z}/{x}/{y}`. For a provider that
    /// ``isDrawnFromVectorTiles`` this is the fallback.
    let urlTemplate: String
    /// Highest real zoom level the source serves. Deeper zooms are overzoomed.
    let maximumZ: Int
    /// Required credits, shown wherever the source is displayed. The links are
    /// terms of use too; see ``TileAttribution``.
    let attribution: TileAttribution
    /// Which of MapKit's own maps this entry draws, or `nil` for a tile source.
    /// Such an entry has nothing to fetch, so everything downstream asks this
    /// rather than the id: whether an overlay is installed
    /// (``TileProvider/renderedBase``) and whether auto-save runs.
    let systemStyle: SystemMapStyle?
    /// Whether this provider's tiles are drawn from the archives
    /// `VectorTileArchives` names, rather than fetched from ``urlTemplate``
    /// alone. See `VectorTileClient` for when the template still answers.
    let isDrawnFromVectorTiles: Bool
    /// The colors a provider that ``isDrawnFromVectorTiles`` is drawn in. Such
    /// providers share the archives and the downloaded countries, and differ
    /// only here or in their ``relief``.
    var vectorPalette: VectorTilePalette = .carto
    /// How a provider that ``isDrawnFromVectorTiles`` draws its relief, from
    /// the elevation squares (`ReliefSquares`), or `nil` for a map that draws
    /// none.
    var relief: VectorTileRelief.Style?

    /// Whether this entry draws MapKit's own base map.
    var usesSystemBaseMap: Bool { systemStyle != nil }

    /// Whether ``urlTemplate``'s tiles can stand in for one the tile server
    /// could not draw. They are Carto's, so only for a map in Carto's colors: a
    /// light tile among dark ones would be filed for a week as one of them.
    var fallsBackToRasterTiles: Bool { vectorPalette.isCarto }

    /// The URL of one tile under `template`, or `nil` when the result does not
    /// parse. The one place the tile placeholders are filled, so the previews
    /// ask for the same URL.
    static func url(template: String, z: Int, x: Int, y: Int) -> URL? {
        let filled = template
            .replacingOccurrences(of: "{z}", with: String(z))
            .replacingOccurrences(of: "{x}", with: String(x))
            .replacingOccurrences(of: "{y}", with: String(y))
        return URL(string: filled)
    }
}

nonisolated extension TileProvider {
    private static let osmMaximumZ = 19

    /// The default, ``openHikesDark`` on a dark phone (``MapChoice``):
    /// OpenStreetMap's data, drawn on the device from the
    /// OpenHikes tile server's vector tiles, with the OSMF's raster tiles as
    /// the fallback. The id and the cache keys are the raster style's, so saved
    /// coverage and stored choices keep answering.
    ///
    /// Named for who draws it: the OpenStreetMap Foundation asks that a map
    /// drawn by someone else from its data not go by its name.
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
        systemStyle: nil,
        isDrawnFromVectorTiles: true
    )

    /// The OSMF's raster tiles alone, offered beside ``openStreetMap`` while
    /// that style is new, to compare. Its own id keeps its tiles apart in the
    /// cache. It goes once the transition is over, and a stored choice then
    /// reads as the default.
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
        systemStyle: nil,
        isDrawnFromVectorTiles: false
    )

    /// The OpenHikes map in dark colors (``VectorTilePalette/dark``).
    ///
    /// An id of its own, because the two maps' pictures of one tile differ. The
    /// archives, the countries and the language are ``openStreetMap``'s.
    ///
    /// No raster tiles stand behind it, so ``urlTemplate`` is never asked. It
    /// still tells a tile's load apart by its address, and is on the OpenHikes
    /// server so that no mistake could send a request for it to the
    /// OpenStreetMap Foundation's.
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
        systemStyle: nil,
        isDrawnFromVectorTiles: true,
        vectorPalette: .dark
    )

    /// The OpenHikes map with its relief, worked out on the device from the
    /// elevation squares (`ReliefShading`, `ReliefContours`), in a palette pale
    /// enough to show it (``VectorTilePalette/terrain``). MapKit lights nothing
    /// on its terrain, so a tilted map reads as mountains only where the
    /// shading is in the tile.
    ///
    /// An id of its own and no raster tiles behind it, as ``openHikesDark``.
    /// Its heights are credited beside the map's data (`ElevationCredit`).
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
        systemStyle: nil,
        isDrawnFromVectorTiles: true,
        vectorPalette: .terrain,
        relief: .light
    )

    /// OpenHikes Terrain in dark colors: ``openHikesDark``'s palette, with the
    /// relief lit for a dark page (``VectorTileRelief/Style/dark``). An id of
    /// its own and no raster tiles behind it, as that map.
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
        systemStyle: nil,
        isDrawnFromVectorTiles: true,
        vectorPalette: .dark,
        relief: .dark
    )

    /// MapKit's own base map: the cheapest thing the app can draw. Nothing is
    /// fetched, saved or downloaded, and `maximumZ` is never read.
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
        systemStyle: .standard,
        isDrawnFromVectorTiles: false
    )

    /// Apple's satellite imagery with road, place and peak labels, which MapKit
    /// calls the hybrid map. MapKit streams the imagery and offers no way to
    /// download it, so the summary says it needs a connection.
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
        systemStyle: .hybrid,
        isDrawnFromVectorTiles: false
    )

    /// All selectable providers, in display order.
    static let all: [TileProvider] = [
        openStreetMap, openHikesDark, openHikesTerrain, openHikesTerrainDark, appleMaps, appleSatellite,
        openStreetMapRaster,
    ]

    /// The ids of the providers that are drawn from vector tiles.
    static let vectorProviderIDs = Set(all.filter(\.isDrawnFromVectorTiles).map(\.id))

    /// The palette of every provider whose palette is not Carto's, by provider
    /// id.
    private static let ownPalettes: [String: VectorTilePalette] = Dictionary(
        uniqueKeysWithValues: all.filter { !$0.vectorPalette.isCarto }.map { ($0.id, $0.vectorPalette) }
    )

    /// The colors the provider with `id` is drawn in from vector tiles. What a
    /// drawing asks with the id out of a tile's key.
    static func vectorPalette(forProviderID id: String) -> VectorTilePalette {
        ownPalettes[id] ?? .carto
    }

    /// How every provider that draws its relief draws it, by provider id.
    private static let reliefStyles: [String: VectorTileRelief.Style] = Dictionary(
        uniqueKeysWithValues: all.compactMap { provider in provider.relief.map { (provider.id, $0) } }
    )

    /// How the provider with `id` draws its relief, or `nil` for one that draws
    /// none.
    static func relief(forProviderID id: String) -> VectorTileRelief.Style? {
        reliefStyles[id]
    }

    /// Whether the tile `key` names may come from its provider's raster
    /// template. See ``fallsBackToRasterTiles``.
    static func fallsBackToRasterTiles(forKey key: String) -> Bool {
        TileCacheKey.named(key).map { vectorPalette(forProviderID: $0.providerID).isCarto } ?? true
    }

    static let `default` = openStreetMap

    /// The maps drawn once in light colors and once in dark ones.
    private static let appearancePairs: [(light: TileProvider, dark: TileProvider)] = [
        (light: openStreetMap, dark: openHikesDark),
        (light: openHikesTerrain, dark: openHikesTerrainDark),
    ]

    /// This map as a light or a dark phone draws it: the half of its pair that
    /// suits, or itself where it has only one look.
    func drawn(onDarkPhone isPhoneDark: Bool) -> TileProvider {
        guard let pair = Self.appearancePairs.first(where: { $0.light.id == id || $0.dark.id == id }) else {
            return self
        }
        return isPhoneDark ? pair.dark : pair.light
    }

    /// The other half of the pair the provider with `id` belongs to, or `nil`
    /// for a map with only one look.
    static func otherAppearance(ofProviderID id: String) -> TileProvider? {
        appearancePairs.firstNonNil { pair in
            if pair.light.id == id { return pair.dark }
            return pair.dark.id == id ? pair.light : nil
        }
    }

    /// The provider with `id`, or the default if none matches, as for a map
    /// the app no longer has.
    ///
    /// The stored id is deliberately *not* rewritten. It travels through iCloud
    /// (``SyncedSetting``), to devices whose build may still have that map.
    static func provider(id: String?) -> TileProvider {
        all.first { $0.id == id } ?? .default
    }
}

/// A tile source ready to draw. The map compares these to decide when to
/// rebuild its overlay.
struct ActiveTileSource: Equatable {
    let providerID: String
    let urlTemplate: String
    let maximumZ: Int
}

extension ActiveTileSource {
    /// The credits this source must display. Read from the catalog every time,
    /// so a source never carries stale ones.
    var attribution: TileAttribution {
        TileProvider.provider(id: providerID).attribution
    }

    /// Not for deciding what the map draws, since a system map has no template:
    /// that is ``TileProvider/renderedBase``.
    init(_ provider: TileProvider) {
        self.init(
            providerID: provider.id,
            urlTemplate: provider.urlTemplate,
            maximumZ: provider.maximumZ
        )
    }
}

extension TileProvider {
    /// What the map draws underneath everything else for this provider.
    var renderedBase: MapBase {
        systemStyle.map(MapBase.system) ?? .tiles(ActiveTileSource(self))
    }
}

/// What the map draws underneath the routes, pins and controls. One value, so
/// nobody can ask for tiles *and* a satellite map: the overlay replaces
/// MapKit's content, so one would be silently ignored.
enum MapBase: Equatable {
    case system(SystemMapStyle)
    case tiles(ActiveTileSource)

    /// The overlay source, or `nil` when MapKit's own map is drawn and none of
    /// the tile pipeline starts.
    var tileSource: ActiveTileSource? {
        guard case let .tiles(source) = self else { return nil }
        return source
    }
}
