//
//  VectorTileRasterizer+Archive.swift
//  OpenHikes
//
//  The one way an archive tile's bytes become a drawn tile, wherever they
//  came from: the tile server (``VectorTileClient``) or a downloaded country
//  (``OfflineCountryDrawing``). Both are the same bytes drawn the same way,
//  so the layers and properties read, the merge of the extras into the
//  basemap, the height formatter and the provider's palette are written
//  here once, and a change to any of them reaches both maps.
//
//  A tile that cannot be read is logged here, in a debug build, and reported
//  back, so the caller decides what it costs: the client forgets the bytes
//  it was served, which the server may not send twice, and a country has
//  nothing to forget. An unreadable basemap draws nothing. Unreadable extras
//  leave the basemap drawn without them, as a basemap with no extras is.
//

import Foundation
import OpenHikesData
import os

nonisolated extension VectorTileRasterizer {
    /// One archive tile's bytes, and where they came from, for the log.
    struct ArchiveBytes: Sendable {
        let data: Data
        /// The server address or the downloaded country the bytes were read
        /// from.
        let origin: String
    }

    /// What became of drawing an archive tile.
    struct ArchiveDrawing: Sendable, Equatable {
        /// The tile, drawn, as PNG bytes: `nil` where the basemap could not
        /// be read or no picture could be made.
        let png: Data?
        /// Whether the basemap's bytes could not be read.
        let basemapUnreadable: Bool
        /// Whether extras were given and their bytes could not be read.
        let extrasUnreadable: Bool
    }

    /// `basemap`, the archive tile `dataTile`, with any `extras` merged into
    /// it, drawn as the tile at `target` in `language`, in the palette of
    /// the provider `providerID` names.
    static func png(
        basemap: ArchiveBytes,
        extras: ArchiveBytes?,
        from dataTile: VectorTileAddress,
        drawing target: VectorTileAddress,
        language: String,
        providerID: String
    ) -> ArchiveDrawing {
        guard var tile = decode(basemap, of: "basemap", language: language) else {
            return ArchiveDrawing(png: nil, basemapUnreadable: true, extrasUnreadable: false)
        }
        var extrasUnreadable = false
        if let extras {
            if let added = decode(extras, of: "extras", language: language) {
                tile = tile.merging(added)
            } else {
                extrasUnreadable = true
            }
        }
        let png = png(
            of: tile,
            from: dataTile,
            drawing: target,
            language: language,
            height: { HikeFormat.elevation(Measurement(value: $0, unit: .meters)) },
            palette: TileProvider.vectorPalette(forProviderID: providerID)
        )
        return ArchiveDrawing(png: png, basemapUnreadable: false, extrasUnreadable: extrasUnreadable)
    }

    /// `bytes`, read with the layers and properties drawn, or `nil`, logged.
    private static func decode(_ bytes: ArchiveBytes, of part: String, language: String) -> MapboxVectorTile? {
        do {
            return try MapboxVectorTile(
                data: bytes.data,
                layerNames: layerNames,
                propertyKeys: propertyKeys(language: language)
            )
        } catch {
            #if DEBUG
            let origin = bytes.origin
            let reason = String(describing: error)
            VectorTileClient.logger.error(
                "Unreadable \(part, privacy: .public) \(origin, privacy: .public): \(reason, privacy: .public)"
            )
            #endif
            return nil
        }
    }
}
