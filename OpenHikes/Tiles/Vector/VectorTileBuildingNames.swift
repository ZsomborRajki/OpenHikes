//
//  VectorTileBuildingNames.swift
//  OpenHikes
//
//  The names of buildings, as OpenStreetMap Carto writes them
//  (`addressing.mss`), from the vector extras' `building_names` layer, because
//  the basemap names a building only as what is in it. Where a point of the
//  same name stands near by, the building's is left out.
//

import CoreGraphics
import Foundation

nonisolated enum VectorTileBuildingNames {
    static let layerName = "building_names"

    /// Carto names a building from this zoom, once it covers ``minimumPixels``
    /// square pixels, and every one from ``everyZ``.
    static let minimumZ = 14
    static let everyZ = 17
    static let minimumPixels: Double = 3000

    /// The buildings' names `reading` offers at its zoom whose points lie on
    /// the picture, the larger building first.
    /// - Parameter points: the tile's points. A building is left out where one
    ///   of its name stands within ``reach``.
    static func candidates(
        in reading: VectorTileReading,
        language: String,
        besides points: [VectorTilePoints.Candidate]
    ) -> [VectorTilePoints.Candidate] {
        let z = reading.target.z
        guard z >= minimumZ, reading.tile.layers[layerName] != nil else { return [] }
        let unit = VectorTileReading.bounds.width / VectorTileRasterizer.styleTileSize
        var named: [String: [CGPoint]] = [:]
        for point in points where point.look.text != nil {
            guard let name = point.lines.first else { continue }
            named[name, default: []].append(point.anchor)
        }
        var found: [VectorTilePoints.Candidate] = []
        for (feature, geometry) in reading.features(in: layerName, type: .point) {
            guard let name = VectorTileLabels.name(of: feature, language: language) else { continue }
            let pixels = (feature.number(VectorTilePoints.sizeKey) ?? 0) * pow(4, Double(z))
            guard z >= everyZ || pixels > minimumPixels else { continue }
            for point in geometry.points(of: feature) where VectorTileReading.bounds.contains(point) {
                let taken = named[name]?.contains { hypot($0.x - point.x, $0.y - point.y) <= reach * unit } ?? false
                guard !taken else { continue }
                found.append(VectorTilePoints.Candidate(
                    anchor: point,
                    lines: [name],
                    look: look,
                    rank: VectorTilePoints.Rank(
                        order: 0,
                        height: -.infinity,
                        pixels: pixels,
                        minimumZoom: .infinity,
                        name: name,
                        x: point.x,
                        y: point.y
                    )
                ))
            }
        }
        return found.sorted { $0.rank < $1.rank }
    }

    /// How a building's name is written: Carto's figures.
    static let look = VectorTilePointStyle.Look(
        lowPriority: false,
        stationOrder: nil,
        showsElevation: false,
        icons: [],
        text: VectorTilePointStyle.Text(
            size: size,
            color: VectorTileStyle.color("#444444"),
            halo: VectorTileStyle.color("#FFFFFF99"),
            haloRadius: 1,
            offset: 0,
            wrapWidth: wrapWidth,
            lineSpacing: lineSpacing,
            face: .regular,
            opacity: 1
        )
    )

    /// How near a point of the same name leaves a building's unwritten, in
    /// the pixels of a 256-pixel tile: about as far as the two names would
    /// stand apart.
    static let reach: CGFloat = 48

    private static let size: CGFloat = 11
    private static let wrapWidth: CGFloat = 22
    private static let lineSpacing: CGFloat = -1.65
}
