//
//  ReliefHeights.swift
//  OpenHikes
//
//  The heights of the ground one map tile covers, for its relief
//  (``ReliefShading``): Copernicus' posts, sampled on a grid of the tile's own
//  and smoothed to a surface with no facets in it.
//
//  The grid is the zoom's alone (``side(atZoom:)``), so the tile beside this
//  one samples the same ground where the two meet, and the relief carries on
//  across their edge (*Tiles* in the repository instructions). Nothing here
//  fetches: ``ReliefSquares`` hands the squares in.
//

import Foundation
import OpenHikesShared

nonisolated struct ReliefHeights: Sendable {
    let tile: VectorTileAddress
    /// Samples along a side of the tile.
    let side: Int
    /// Samples beyond each of the tile's edges.
    let margin: Int
    /// A height in metres for each sample, row by row from the north-west,
    /// ``width`` to a row. `nan` where Copernicus gives none.
    let heights: [Float]
    /// The same ground smoothed until only its ranges are left, which the
    /// shading lights beside it.
    let broad: [Float]
    /// The ground between one sample and the next, in metres, for each row.
    let metersPerSample: [Float]

    /// Samples in a row, and rows, the margins' included.
    var width: Int { side + 2 * margin }

    /// The shallowest zoom a tile is given relief at: a zoom-10 tile in the
    /// Alps would be a dozen squares and over a megabyte.
    static let minimumZoom = 11

    /// The zoom whose grid every closer tile is a part of, half the samples a
    /// zoom: the posts are thirty metres apart, and nothing finer is there.
    static let nativeZoom = 14
    private static let nativeSide = 256
    private static let smallestSide = 4

    /// Samples along a tile's side at `zoom`.
    static func side(atZoom zoom: Int) -> Int {
        max(nativeSide >> max(zoom - nativeZoom, 0), smallestSide)
    }

    /// How many samples each way are averaged into one, where a sample is wider
    /// than a post, so a ridge between two samples is not missed.
    static func supersampling(atZoom zoom: Int) -> Int {
        zoom < supersampledBelowZoom ? 2 : 1
    }

    private static let supersampledBelowZoom = 12
}

// MARK: - Where a tile's samples are

nonisolated extension ReliefHeights {
    /// The ground a tile's samples cover, margins and all.
    struct Frame: Sendable {
        let tile: VectorTileAddress
        let side: Int
        let margin: Int
        /// The whole world's width in samples at this zoom.
        var worldSamples: Double { Double(side) * Double(1 << tile.z) }

        var width: Int { side + 2 * margin }

        /// The latitude of row `row`'s samples, row 0 being the northern
        /// margin's first; `offset` is how far into the sample, 0 to 1.
        func latitude(ofRow row: Int, offset: Double = Self.middle) -> Double {
            let unitY = (Double(tile.y) * Double(side) + Double(row - margin) + offset) / worldSamples
            return Mercator.latitude(unitY: unitY.clamped(to: 0...1))
        }

        /// The longitude of column `column`'s samples. Past the antimeridian it
        /// runs on beyond ±180°, and the posts wrap.
        func longitude(ofColumn column: Int, offset: Double = Self.middle) -> Double {
            let unitX = (Double(tile.x) * Double(side) + Double(column - margin) + offset) / worldSamples
            return Mercator.longitude(unitX: unitX)
        }

        /// The ground one sample of row `row` is across, in metres.
        func metersPerSample(atRow row: Int) -> Double {
            let latitude = latitude(ofRow: row) * .pi / Self.halfTurnDegrees
            return Mercator.equatorialCircumferenceMeters * cos(latitude) / worldSamples
        }

        static let middle = 0.5
        private static let halfTurnDegrees: Double = 180
    }

    /// The samples a tile takes. A wider margin takes in rows nearer the pole,
    /// which are smoothed further (``smoothing(ofRow:in:)``), so the margin is
    /// worked out again until it holds the smoothing of every row it takes in.
    static func frame(of tile: VectorTileAddress) -> Frame {
        let side = side(atZoom: tile.z)
        var frame = Frame(tile: tile, side: side, margin: 0)
        for _ in 0..<marginPasses {
            let reach = (0..<frame.width).reduce(0) { widest, row in
                let sigma = smoothing(ofRow: row, in: frame)
                return max(widest, ReliefSmoothing.reach(sigma: max(sigma.across, sigma.down)))
            }
            let margin = reach + ReliefSmoothing.broadReach + pictureMargin
            guard margin > frame.margin else { break }
            frame = Frame(tile: tile, side: side, margin: margin)
        }
        return frame
    }

    /// How many times the margin is worked out at the most. The second settles
    /// it everywhere but beside the pole.
    private static let marginPasses = 4

    /// Samples kept beyond the reach of both smoothings: one for the slope, and
    /// three for the picture's own scaling up to the tile.
    static let pictureMargin = 4

    /// How far the samples of row `row` are smoothed, in samples: about half a
    /// post each way, because the slope between posts changes at each one and
    /// would shade a hillside as facets, and at least the zoom's own
    /// generalization.
    ///
    /// By the row's own latitude, never the tile's: a post is as many samples
    /// deep as the row is far from the equator, and a band of latitude spaces
    /// its posts by half again beyond the 50th parallel. Tiles either side of
    /// it smooth the rows they share alike only because each row says for
    /// itself how far.
    static func smoothing(ofRow row: Int, in frame: Frame) -> (across: Double, down: Double) {
        let latitude = frame.latitude(ofRow: row)
        let tileSouth = Int(latitude.rounded(.down))
        let postsPerDegree = Double(ElevationSquareGrid.postsPerDegreeOfLongitude(tileSouth: tileSouth))
        // The cosine of the latitude is in the post's metres and in the
        // sample's, and so in neither's share.
        let postAcross = frame.worldSamples / (fullTurnDegrees * postsPerDegree)
        let postDown = frame.worldSamples
            / (fullTurnDegrees * Double(ElevationSquareGrid.postsPerDegreeOfLatitude))
            / cos(latitude * .pi / (fullTurnDegrees / 2))
        let least = generalization(atZoom: frame.tile.z)
        return (max(postAcross * postShare, least), max(postDown * postShare, least))
    }

    private static let postShare = 0.5
    private static let fullTurnDegrees: Double = 360

    /// The least smoothing at `zoom`, in samples: more the wider the tile, so
    /// the shading draws ranges rather than gullies.
    static func generalization(atZoom zoom: Int) -> Double {
        let index = (zoom - minimumZoom).clamped(to: 0...(generalizations.count - 1))
        return generalizations[index]
    }

    // swiftlint:disable:next no_magic_numbers
    private static let generalizations = [1.3, 1.1, 0.9, 0.7] // From the shallowest shaded zoom on.

    static func squares(under tile: VectorTileAddress) -> [ElevationSquare] {
        ElevationMosaic.Span(frame(of: tile)).squares
    }
}

// MARK: - Sampling

nonisolated extension ReliefHeights {
    /// The heights under `tile`, sampled from `squares`: each a file, or `nil`
    /// for one at sea level. Ground whose square is not among them has no
    /// height.
    init(tile: VectorTileAddress, squares: [ElevationSquare: ElevationSquareFile?]) {
        let frame = Self.frame(of: tile)
        self.init(frame: frame, mosaic: ElevationMosaic(ElevationMosaic.Span(frame), squares: squares))
    }

    init(frame: Frame, mosaic: ElevationMosaic) {
        let fine = Self.supersampling(atZoom: frame.tile.z)
        let width = frame.width
        var sampled = [Float](repeating: 0, count: width * width)
        let longitudes = (0..<width * fine).map { index in
            frame.longitude(ofColumn: index / fine, offset: (Double(index % fine) + Frame.middle) / Double(fine))
        }
        let share = 1 / Float(fine * fine)
        for row in 0..<width {
            for part in 0..<fine {
                let latitude = frame.latitude(ofRow: row, offset: (Double(part) + Frame.middle) / Double(fine))
                let line = mosaic.heights(atLatitude: latitude, longitudes: longitudes)
                for column in 0..<width {
                    var sum: Float = 0
                    for step in 0..<fine {
                        sum += line[column * fine + step]
                    }
                    sampled[row * width + column] += sum * share
                }
            }
        }
        let sigmas = (0..<width).map { Self.smoothing(ofRow: $0, in: frame) }
        let smoothed = ReliefSmoothing.smoothed(sampled, width: width, sigmas: sigmas)
        tile = frame.tile
        side = frame.side
        margin = frame.margin
        heights = smoothed
        broad = ReliefSmoothing.broad(smoothed, width: width)
        metersPerSample = (0..<width).map { Float(frame.metersPerSample(atRow: $0)) }
    }
}
