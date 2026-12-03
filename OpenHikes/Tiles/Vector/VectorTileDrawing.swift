//
//  VectorTileDrawing.swift
//  OpenHikes
//
//  What tells the colors this build draws the vector maps in from another
//  build's: each map's palette (``VectorTilePalette/tables``) and the light
//  and shade its relief lays over the ground (``ReliefShading/Look``). The
//  cache files a drawn tile under a key that says nothing of either, so a
//  tile an earlier build drew would answer for up to a week beside the ones
//  this build draws, and a lake would be two blues either side of a tile's
//  edge. So it is kept with the archives (``VectorTileArchives``), and a
//  launch that draws in other colors draws again what was drawn before it,
//  as a launch in another language does. A saved copy stays the tile until
//  its redraw lands, and with no signal stays the tile.
//
//  It is worked out from the colors themselves, so it changes with them,
//  and with nothing else, and nobody has to remember to change it. What a
//  palette's rule works out, and the style's widths and order, are not in
//  it: a build that changes only those is drawn as the archives next move.
//

import CryptoKit
import Foundation

nonisolated enum VectorTileDrawing {
    /// One map drawn from vector tiles, as its colors go.
    struct Map {
        let providerID: String
        let palette: VectorTilePalette
        /// Its relief's light and shade, or `nil` for a map with none.
        let shading: ReliefShading.Look?
    }

    /// This build's: every map in the catalog drawn from vector tiles.
    static let current = fingerprint(of: TileProvider.vectorSources.keys.map { id in
        Map(
            providerID: id,
            palette: TileProvider.vectorPalette(forProviderID: id),
            shading: TileProvider.relief(forProviderID: id)?.shading
        )
    })

    /// A digest of `maps`' colors: the same for the same colors, whatever
    /// order the maps come in.
    static func fingerprint(of maps: [Map]) -> String {
        let text = maps.sorted { $0.providerID < $1.providerID }.map { map in
            let shading = map.shading.map { String(describing: $0) } ?? "level"
            return "\(map.providerID)|\(map.palette.tables)|\(shading)"
        }
        return SHA256.hash(data: Data(text.joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
