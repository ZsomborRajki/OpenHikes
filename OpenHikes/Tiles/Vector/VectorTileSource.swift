//
//  VectorTileSource.swift
//  OpenHikes
//
//  Where a provider's vector tiles come from: a PMTiles archive on the
//  OpenHikes tile server, served as Mapbox Vector Tiles in Protomaps' URL
//  scheme. A second archive, the extras, holds what the basemap leaves out,
//  listed in `Scripts/lib/vector-extras.yml` and built by
//  `Scripts/vector-extras.sh`. The raster tiles stand behind a map in Carto's
//  colors alone (`TileProvider.fallsBackToRasterTiles`).
//

import Foundation

/// One archive on the tile server: `<archive>/<z>/<x>/<y>.mvt`.
nonisolated struct VectorTileSource: Codable, Hashable, Sendable {
    /// The archive's address, without a trailing slash.
    let archiveURL: URL
    /// The deepest zoom the archive holds. A deeper tile is drawn from the one
    /// at this zoom that contains it.
    let maximumZ: Int
    /// The extras archive drawn into the same tiles, if there is one.
    var extras: Extras?

    struct Extras: Codable, Hashable, Sendable {
        let archiveURL: URL
        /// The widest zoom it holds anything at: a wider tile does not ask.
        let minimumZ: Int
    }

    func url(of tile: VectorTileAddress) -> URL {
        archiveURL.appending(path: "\(tile.z)/\(tile.x)/\(tile.y).mvt")
    }

    /// Where the extras for `tile`, an archive tile, are, or `nil` for none.
    func extrasURL(of tile: VectorTileAddress) -> URL? {
        guard let extras, tile.z >= extras.minimumZ else { return nil }
        return extras.archiveURL.appending(path: "\(tile.z)/\(tile.x)/\(tile.y).mvt")
    }

    /// The archive tile `tile` is drawn from.
    func dataTile(for tile: VectorTileAddress) -> VectorTileAddress {
        let shift = max(tile.z - maximumZ, 0)
        return VectorTileAddress(z: tile.z - shift, x: tile.x >> shift, y: tile.y >> shift)
    }
}

/// A tile by zoom, column and row, in the slippy-map grid.
nonisolated struct VectorTileAddress: Hashable, Sendable {
    let z: Int
    let x: Int
    let y: Int
}
