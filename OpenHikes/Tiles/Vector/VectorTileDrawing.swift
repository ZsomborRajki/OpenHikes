//
//  VectorTileDrawing.swift
//  OpenHikes
//
//  A drawn tile's key says nothing of its colors or which trail icons were
//  visible at its zoom. For up to a week, a lake could change color at the
//  edge of an older tile, or a bench stay missing on a familiar path.
//  ``VectorTileArchives`` keeps this digest alongside the archives and the
//  language, so a change to any of them draws the tile again. A saved copy
//  stays the tile until its redraw lands, and with no signal stays the tile.
//
//  The inputs are the palette tables, the relief's lighting and the zoom
//  and access rules for early icons. Changes to calculated colors, widths
//  and drawing order still take effect as the archives next move.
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

    /// The same drawing whatever order the maps and icons come in.
    static func fingerprint(
        of maps: [Map],
        trailIcons: [String: VectorTilePointStyle.TrailIcon] = VectorTilePointStyle.trailIcons
    ) -> String {
        let text = maps.sorted { $0.providerID < $1.providerID }.map { map in
            let shading = map.shading.map { String(describing: $0) } ?? "level"
            return "\(map.providerID)|\(map.palette.tables)|\(shading)"
        }
        let icons = trailIcons.sorted { $0.key < $1.key }.map { key, rule in
            let access = rule.allowedAccess.sorted().joined(separator: ",")
            return "\(key)|\(rule.zoom)|\(access)"
        }
        return SHA256.hash(data: Data((text + icons).joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
