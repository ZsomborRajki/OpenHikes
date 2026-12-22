//
//  VectorTileReading.swift
//  OpenHikes
//
//  An archive tile read as the tile that is drawn of it: what the painter
//  and the choosers of names, icons, plates and arrows all ask it for.
//

import CoreGraphics

/// One archive tile, the one at `source`, read as the tile at `target`,
/// which is `source` or a tile inside it.
nonisolated struct VectorTileReading {
    let tile: MapboxVectorTile
    let source: VectorTileAddress
    let target: VectorTileAddress

    /// The picture, in its own pixels.
    static let bounds = CGRect(
        x: 0,
        y: 0,
        width: VectorTileRasterizer.pixelSize,
        height: VectorTileRasterizer.pixelSize
    )

    /// The features of `type` in `layerName`, each with where it goes on the
    /// picture. Read as they are walked: a dense tile's layers are walked
    /// several times over, for a few features each time.
    func features(
        in layerName: String,
        type: MapboxVectorTile.GeometryType
    ) -> some Sequence<(MapboxVectorTile.Feature, VectorTileGeometry)> {
        let geometry = geometry(of: layerName)
        return (tile.layers[layerName]?.features ?? []).lazy.filter { $0.type == type }.map { ($0, geometry) }
    }

    /// Where `layerName`'s grid goes on the picture: the usual grid, for a
    /// layer the tile does not have.
    func geometry(of layerName: String) -> VectorTileGeometry {
        VectorTileGeometry(
            extent: tile.layers[layerName]?.extent ?? MapboxVectorTile.defaultExtent,
            source: source,
            target: target
        )
    }
}
