//
//  VectorTileRasterizer+Archive.swift
//  OpenHikes
//
//  The one way an archive tile's bytes become a drawn tile, whether the tile
//  server's (``VectorTileClient``) or a downloaded country's
//  (``OfflineCountryDrawing``), so that a change to how they are read or drawn
//  reaches both maps.
//
//  A tile that cannot be read is reported back, so the caller decides what it
//  costs: the client forgets the bytes it was served, and a country has nothing
//  to forget. An unreadable basemap draws nothing, and unreadable extras leave
//  the basemap drawn without them.
//

import Foundation
import OpenHikesData
import os

nonisolated extension VectorTileRasterizer {
    struct ArchiveBytes: Sendable {
        let data: Data
        /// The server address or the downloaded country they were read from,
        /// for the log.
        let origin: String
    }

    struct ArchiveDrawing: Sendable, Equatable {
        /// The drawn tile, or `nil` where the basemap could not be read or no
        /// picture could be made.
        let png: Data?
        let basemapUnreadable: Bool
        /// Whether extras were given and could not be read.
        let extrasUnreadable: Bool
    }

    /// `basemap`, the archive tile `dataTile`, with any `extras` merged into
    /// it, drawn as the tile at `target` in the palette of the provider
    /// `providerID` names, and with `heights` lit as that provider lights its
    /// relief, where it draws any.
    static func png(
        basemap: ArchiveBytes,
        extras: ArchiveBytes?,
        from dataTile: VectorTileAddress,
        drawing target: VectorTileAddress,
        language: String,
        providerID: String,
        heights: ReliefHeights? = nil
    ) -> ArchiveDrawing {
        guard let tile = archiveTile(basemap, of: .basemap, language: language) else {
            return ArchiveDrawing(png: nil, basemapUnreadable: true, extrasUnreadable: false)
        }
        return png(
            basemap: tile,
            extras: extras,
            from: dataTile,
            drawing: target,
            language: language,
            providerID: providerID,
            heights: heights
        )
    }

    /// The same, from a basemap already read by
    /// ``archiveTile(_:of:language:)``, for a caller that falls back on an
    /// unreadable basemap without waiting for its extras.
    static func png(
        basemap tile: MapboxVectorTile,
        extras: ArchiveBytes?,
        from dataTile: VectorTileAddress,
        drawing target: VectorTileAddress,
        language: String,
        providerID: String,
        heights: ReliefHeights? = nil
    ) -> ArchiveDrawing {
        var tile = tile
        var extrasUnreadable = false
        if let extras {
            if let added = archiveTile(extras, of: .extras, language: language) {
                tile = tile.merging(added)
            } else {
                extrasUnreadable = true
            }
        }
        let image = image(
            of: tile,
            from: dataTile,
            drawing: target,
            language: language,
            height: { HikeFormat.elevation($0) },
            palette: TileProvider.vectorPalette(forProviderID: providerID),
            relief: relief(of: heights, providerID: providerID)
        )
        return ArchiveDrawing(
            png: image.flatMap { png($0) },
            basemapUnreadable: false,
            extrasUnreadable: extrasUnreadable
        )
    }

    /// `heights` as the provider `providerID` names draws its relief, or `nil`
    /// for a provider that draws none. Its lines are counted in the unit a
    /// summit's height beside them is written in, `locale`'s.
    static func relief(
        of heights: ReliefHeights?,
        providerID: String,
        locale: Locale = .autoupdatingCurrent
    ) -> VectorTileRelief? {
        guard let heights, let style = TileProvider.relief(forProviderID: providerID) else { return nil }
        return VectorTileRelief(heights: heights, style: style, unit: .reading(in: locale))
    }

    enum ArchivePart: String, Sendable {
        case basemap = "basemap"
        case extras = "extras"
    }

    /// `bytes`, read with the layers and properties drawn, or `nil`, logged.
    static func archiveTile(_ bytes: ArchiveBytes, of part: ArchivePart, language: String) -> MapboxVectorTile? {
        do {
            return try MapboxVectorTile(
                data: bytes.data,
                layerNames: layerNames,
                propertyKeys: propertyKeys(language: language)
            )
        } catch {
            #if DEBUG
            let origin = bytes.origin
            let name = part.rawValue
            let reason = String(describing: error)
            VectorTileClient.logger.error(
                "Unreadable \(name, privacy: .public) \(origin, privacy: .public): \(reason, privacy: .public)"
            )
            #endif
            return nil
        }
    }
}
