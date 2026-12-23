//
//  VectorTileDrawing.swift
//  OpenHikes
//
//  A digest of what a drawn tile looks like that its key says nothing of, kept
//  by ``VectorTileArchives`` so that a change draws every tile again. It covers
//  the palette tables, the relief's light and the zoom and access rules for
//  early icons. A change to calculated colors, widths or drawing order reaches
//  a stored tile only once it is past its age, or drawn again for another
//  reason such as new archives: until then old and new stand side by side.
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
    static let current = fingerprint(of: TileProvider.vectorProviderIDs.map { id in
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
