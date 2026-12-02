//
//  ReliefHeights.swift
//  OpenHikes
//
//  The heights of the ground one map tile covers, for the relief a tile is
//  shaded with (``ReliefShading``): Copernicus' posts out of the elevation
//  squares (``ElevationSquareGrid``), sampled on a grid of the tile's own, in
//  the tile's projection, and smoothed to a surface with no facets in it.
//
//  ## A grid every tile agrees on
//
//  A tile's samples are ``side(atZoom:)`` to a side, the first half a sample
//  in from its corner, with a margin of more beyond each edge. The count is
//  the zoom's alone, so the tile beside this one samples the same ground at
//  the same places where the two meet, and its relief carries on across the
//  edge (see *Tiles* in the repository instructions). From zoom 14 the count
//  halves with each zoom, so every closer tile is a part of the one grid:
//  Copernicus' posts are thirty metres apart, and nothing finer is there to
//  be sampled.
//
//  ## A surface, not posts
//
//  Between four posts a height is the plane ``ElevationSquareGrid`` reads,
//  whose slope changes at every post: shaded as it is, a hillside is a
//  quilt of facets, each a post wide. So the samples are smoothed over
//  about a post (``smoothing(ofRow:in:)``), which leaves the slope
//  continuous, and, where a tile shows whole ranges, over a little more, so
//  the shading draws the mountain rather than every gully on it. How far is
//  each row's own, by its latitude, so the rows two tiles share are
//  smoothed alike whichever tile asks.
//  Where a sample is wider than a post, several are taken and averaged, so
//  a ridge between two samples is not missed.
//
//  Nothing here fetches: the squares are handed in, decoded, by whoever read
//  them (``ReliefSquares``), and ``squares(under:)`` says which.
//

import Foundation
import OpenHikesShared

nonisolated struct ReliefHeights: Sendable {
    /// The tile whose ground this is.
    let tile: VectorTileAddress
    /// Samples along a side of the tile.
    let side: Int
    /// Samples beyond each of the tile's edges.
    let margin: Int
    /// A height in metres for each sample, row by row from the north-west,
    /// ``width`` to a row. `nan` where Copernicus gives none.
    let heights: [Float]
    /// The same ground smoothed until only its ranges are left
    /// (``ReliefSmoothing/broad(_:width:)``), which the shading lights
    /// beside the ground as it is.
    let broad: [Float]
    /// The ground between one sample and the next, in metres, for each row.
    let metersPerSample: [Float]

    /// Samples in a row, and rows: the tile's and the margins'.
    var width: Int { side + 2 * margin }

    /// The shallowest zoom a tile is given relief at. A wider tile covers
    /// more squares than a map should fetch to draw it: a zoom-10 tile in
    /// the Alps is a dozen squares and over a megabyte.
    static let minimumZoom = 11

    /// The zoom whose grid every closer tile is a part of.
    static let nativeZoom = 14
    private static let nativeSide = 256
    private static let smallestSide = 4

    /// Samples along a tile's side at `zoom`.
    static func side(atZoom zoom: Int) -> Int {
        max(nativeSide >> max(zoom - nativeZoom, 0), smallestSide)
    }

    /// How many samples each way are averaged into one, where a sample is
    /// wider than Copernicus' posts are apart.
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

        /// The latitude of row `row`'s samples, row 0 being the first of the
        /// northern margin; `offset` is how far into the sample, 0 to 1.
        func latitude(ofRow row: Int, offset: Double = Self.middle) -> Double {
            let unitY = (Double(tile.y) * Double(side) + Double(row - margin) + offset) / worldSamples
            return Mercator.latitude(unitY: min(max(unitY, 0), 1))
        }

        /// The longitude of column `column`'s samples. Past the antimeridian
        /// it runs on beyond ±180°, and the posts wrap.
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

    /// The samples a tile at `tile` takes, with room in the margin for the
    /// smoothing, the slope read off the smoothed surface, and the scaling
    /// of the picture made from it.
    ///
    /// The smoothing is each row's own (``smoothing(ofRow:in:)``), and a
    /// wider margin takes in rows nearer the pole, which are smoothed
    /// further, so the margin is worked out again until it holds the
    /// smoothing of every row it takes in.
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

    /// How many times the margin is worked out at the most. The second
    /// settles it everywhere but beside the pole, where a wider margin's
    /// rows are smoothed further still.
    private static let marginPasses = 4

    /// Samples kept beyond the smoothings' reach, the fine one's and the
    /// broad one's after it: one for the slope, and three for the picture's
    /// own scaling up to the tile. So the tile beside this one comes to the
    /// same ground, smoothed both ways, along their edge.
    static let pictureMargin = 4

    /// How far the samples of row `row` are smoothed, in samples, across
    /// and down: about half a post each way, so the planes between posts
    /// become one surface, and at least the zoom's own generalization.
    ///
    /// By the row's own latitude, never the tile's: a post is as many
    /// samples deep as the row is far from the equator, and as many across
    /// as its band of latitude spaces its posts, which changes by half
    /// again from one row to the next across the 50th parallel. Two tiles
    /// either side of that parallel smooth the rows they share alike only
    /// because each row says for itself how far.
    static func smoothing(ofRow row: Int, in frame: Frame) -> (across: Double, down: Double) {
        let latitude = frame.latitude(ofRow: row)
        let tileSouth = Int(latitude.rounded(.down))
        let postsPerDegree = Double(ElevationSquareGrid.postsPerDegreeOfLongitude(tileSouth: tileSouth))
        // A post's width in samples. The cosine of the latitude is in the
        // post's metres and in the sample's, and so in neither's share.
        let postAcross = frame.worldSamples / (fullTurnDegrees * postsPerDegree)
        let postDown = frame.worldSamples
            / (fullTurnDegrees * Double(ElevationSquareGrid.postsPerDegreeOfLatitude))
            / cos(latitude * .pi / (fullTurnDegrees / 2))
        let least = generalization(atZoom: frame.tile.z)
        return (max(postAcross * postShare, least), max(postDown * postShare, least))
    }

    /// The share of a post the samples are smoothed over.
    private static let postShare = 0.5
    private static let fullTurnDegrees: Double = 360

    /// The least smoothing at `zoom`, in samples: more the wider the tile,
    /// where the shading is to draw ranges rather than gullies.
    static func generalization(atZoom zoom: Int) -> Double {
        let index = min(max(zoom - minimumZoom, 0), generalizations.count - 1)
        return generalizations[index]
    }

    // swiftlint:disable:next no_magic_numbers
    private static let generalizations = [1.3, 1.1, 0.9, 0.7] // From the shallowest shaded zoom on.

    /// The elevation squares a tile's relief is sampled from.
    static func squares(under tile: VectorTileAddress) -> [ElevationSquare] {
        ElevationMosaic.Span(frame(of: tile)).squares
    }
}

// MARK: - Sampling

nonisolated extension ReliefHeights {
    /// The heights under `tile`, sampled from `squares`: each a file, or
    /// `nil` for a square at sea level, which the archive holds as none.
    /// `nil` when a square the tile needs is missing from `squares`, unless
    /// `leavingMissingUnknown`: the ground of such a square then has no
    /// height, and the tile has the relief of the rest.
    init?(
        tile: VectorTileAddress,
        squares: [ElevationSquare: ElevationSquareFile?],
        leavingMissingUnknown: Bool = false
    ) {
        let frame = Self.frame(of: tile)
        let posts = ElevationMosaic(
            ElevationMosaic.Span(frame),
            squares: squares,
            leavingMissingUnknown: leavingMissingUnknown
        )
        guard let posts else { return nil }
        self.init(frame: frame, mosaic: posts)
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
