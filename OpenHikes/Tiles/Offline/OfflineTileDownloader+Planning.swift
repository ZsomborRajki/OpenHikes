//
//  OfflineTileDownloader+Planning.swift
//  OpenHikes
//

import CoreLocation
import Foundation
import OpenHikesData

nonisolated extension OfflineTileDownloader {
    nonisolated struct Tile: Sendable {
        let z: Int
        let x: Int
        let y: Int

        func url(from template: String) -> URL? {
            TileProvider.url(template: template, z: z, x: x, y: y)
        }

        func cacheKey(providerID: String) -> String {
            TileCacheKey.namespaced(
                providerID: providerID,
                z: z,
                x: x,
                y: y
            )
        }
    }

    /// What a download sets out to save, and the box it was planned over, which
    /// every record it claims is stamped with. Read off the hike when the run
    /// ends, the box could be a redrawn trail's.
    nonisolated struct Plan: Sendable {
        let tiles: [Tile]
        /// `nil` only for an empty route, which plans no tiles either.
        let footprint: OfflineDownloadFootprint?
    }

    /// `@concurrent`, so planning is off the main actor and still in the
    /// download's own task, which cancelling it stops.
    @concurrent
    static func plannedTiles(
        for route: [RouteCoordinate],
        maxZoom: Int,
        providerID: String
    ) async throws(CancellationError) -> Plan {
        assertOffMainThread(
            "Offline-download planning must stay off the main thread"
        )
        let box = try TileBoundingBox(route: route.clCoordinates())
        let result = tiles(
            covering: box,
            minZoom: minZoom,
            maxZoom: maxZoom,
            budget: tileBudget(forProviderID: providerID)
        )
        guard !Task.isCancelled else { throw CancellationError() }
        return Plan(tiles: result, footprint: box?.footprint)
    }

    /// What an unfinished run of the same download already saved and claimed:
    /// the union of the hike's *partial* records for this provider and depth.
    /// Both, because tiles are namespaced by provider, and a shallower run
    /// saved none of the deeper levels.
    ///
    /// A complete record contributes nothing. It lists no keys, and working
    /// them out is too much for the main actor. A run over a whole map
    /// therefore plans the full grid, and reuses it in
    /// `TileCache.saveTileDurably(forKey:url:)`, where a tile already saved
    /// makes no request.
    static func resumableKeys(
        from records: [OfflineDownloadRecord],
        source: ActiveTileSource
    ) -> Set<String> {
        var keys = Set<String>()
        for record in records
        where record.providerID == source.providerID && record.maxZoom == source.maximumZ {
            guard !record.savedTileKeys.isEmpty else {
                continue
            }
            keys.formUnion(record.savedTileKeys)
        }
        return keys
    }

    /// The cache keys of every tile a download planned over `box` would
    /// produce. Recomputing yields exactly the saved set.
    static func tileKeys(
        in box: TileBoundingBox?,
        providerID: String,
        providerMaxZoom: Int,
        maxZoom: Int
    ) -> [String] {
        let clamped = min(max(maxZoom, minZoom), providerMaxZoom)
        return tiles(
            covering: box,
            minZoom: minZoom,
            maxZoom: clamped,
            budget: tileBudget(forProviderID: providerID)
        ).map { tile in
            tile.cacheKey(providerID: providerID)
        }
    }

    /// The keys of every tile these downloads saved.
    ///
    /// A complete record's are worked out from the box it was planned over,
    /// because the trail may have been redrawn since. `route` stands in only
    /// for a record written before the box was kept.
    ///
    /// A tile budget's worth of work per record, so never on the main thread,
    /// and cancellable.
    static func storedTileKeys(
        route: [CLLocationCoordinate2D],
        offlineDownloads: [OfflineDownloadRecord]
    ) throws(CancellationError) -> [String] {
        assertOffMainThread(
            "storedTileKeys(route:offlineDownloads:) does O(tileBudget) trig work " +
            "per download record — call it off the main thread"
        )
        guard !offlineDownloads.isEmpty else { return [] }
        var keys = Set<String>()
        for record in offlineDownloads {
            // Every record, because each is a sizeable unit of work.
            guard !Task.isCancelled else { throw CancellationError() }
            if !record.savedTileKeys.isEmpty {
                keys.formUnion(record.savedTileKeys)
                continue
            }
            let provider = TileProvider.provider(id: record.providerID)
            keys.formUnion(
                tileKeys(
                    in: record.footprint.map(TileBoundingBox.init) ?? TileBoundingBox(route: route),
                    providerID: record.providerID,
                    providerMaxZoom: provider.maximumZ,
                    maxZoom: record.maxZoom
                )
            )
        }
        return Array(keys)
    }

    /// Enumerates the tiles covering a route's bounding box from the overview
    /// zoom up, stopping before a zoom level that would exceed the tile budget.
    private static func tiles(
        covering box: TileBoundingBox?,
        minZoom: Int,
        maxZoom: Int,
        budget: Int
    ) -> [Tile] {
        guard maxZoom >= minZoom, let box else { return [] }

        // A route too sprawling for the overview zoom gets a shallower one.
        // Returning nothing would read as "Nothing to save."
        var overviewZoom = minZoom
        while overviewZoom > 0, box.tileCount(at: overviewZoom) > budget {
            overviewZoom -= 1
        }

        var tiles: [Tile] = []
        var running = 0
        for z in overviewZoom...maxZoom {
            let count = box.tileCount(at: z)
            guard running + count <= budget else { break }

            let n = 1 << z
            let (firstColumn, columnCount) = box.columns(at: z)
            let (firstRow, rowCount) = box.rows(at: z)
            for column in 0..<columnCount {
                // Columns wrap: a route across the antimeridian continues at
                // column zero.
                let x = SlippyTileMath.wrap(firstColumn + column, to: n)
                for row in 0..<rowCount {
                    tiles.append(
                        Tile(z: z, x: x, y: firstRow + row)
                    )
                }
            }
            running += count
        }
        return tiles
    }
}
