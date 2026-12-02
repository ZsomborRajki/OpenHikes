//
//  ReliefHeightsTests.swift
//  OpenHikesTests
//
//  The heights a tile's relief is drawn from: where its samples are, which
//  squares they are read from, and what they come to. The cases worth
//  having are the ones a map shows as a fault: a seam where two tiles
//  disagree about the ground they share, a tile shaded from too few squares,
//  and ground with no heights read as ground at sea level.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import RealModule
import Testing

@Suite("Relief heights")
struct ReliefHeightsTests {
    private static let alps = ReliefFixture.alps

    /// A slope whose height is a plane in degrees, some two metres a sample
    /// each way at zoom 13.
    private static func plane(_ latitude: Double, _ longitude: Double) -> Double {
        1500 + (latitude - 47.6) * 20_000 + (longitude - 12.95) * 10_000
    }

    // MARK: - The grid

    @Test("a tile's samples are 256 to a side to zoom 14, and half as many with each zoom after")
    func sideByZoom() {
        #expect((11...14).allSatisfy { ReliefHeights.side(atZoom: $0) == 256 })
        #expect(ReliefHeights.side(atZoom: 15) == 128)
        #expect(ReliefHeights.side(atZoom: 16) == 64)
        #expect(ReliefHeights.side(atZoom: 19) == 8)
        #expect(ReliefHeights.side(atZoom: 22) == 4, "never fewer than the scaling needs")
    }

    @Test("a closer tile's samples are the wider tile's own, so every zoom past 14 shades one grid")
    func closerTilesShareTheGrid() {
        let wide = ReliefHeights.frame(of: VectorTileAddress(z: 14, x: 8780, y: 5714))
        let close = ReliefHeights.frame(of: VectorTileAddress(z: 15, x: 17_561, y: 11_429))
        // The closer tile is the wider one's south-east quarter.
        let half = wide.side / 2
        for step in [0, 1, 63, 127] {
            let wideLongitude = wide.longitude(ofColumn: wide.margin + half + step)
            let closeLongitude = close.longitude(ofColumn: close.margin + step)
            let wideLatitude = wide.latitude(ofRow: wide.margin + half + step)
            let closeLatitude = close.latitude(ofRow: close.margin + step)
            #expect(wideLongitude.isApproximatelyEqual(to: closeLongitude, absoluteTolerance: 1e-12))
            #expect(wideLatitude.isApproximatelyEqual(to: closeLatitude, absoluteTolerance: 1e-12))
        }
    }

    @Test("the margin has room for every row's smoothing and for the picture's own scaling")
    func marginHoldsTheSmoothing() {
        // Zoom 14's tiles either side of the 50th parallel, and one beside
        // the pole, among them: where a row is smoothed furthest.
        let tiles = (11...18).map { VectorTileAddress(z: $0, x: (1 << $0) / 2 + 3, y: (1 << $0) / 3) }
            + [Self.northOfFifty, Self.southOfFifty, VectorTileAddress(z: 14, x: 9000, y: 40)]
        for tile in tiles {
            let frame = ReliefHeights.frame(of: tile)
            let reaches = (0..<frame.width).map { row in
                let sigma = ReliefHeights.smoothing(ofRow: row, in: frame)
                return ReliefSmoothing.reach(sigma: max(sigma.across, sigma.down))
            }
            let widest = reaches.max() ?? 0
            let room = frame.margin - ReliefHeights.pictureMargin - ReliefSmoothing.broadReach
            #expect(room >= widest, "\(tile.z)/\(tile.x)/\(tile.y)")
        }
    }

    // MARK: - A row's own smoothing

    /// Two tiles of zoom 14, one above the other, with the 50th parallel
    /// through the upper one a little below its middle. North of that
    /// parallel Copernicus has a post every arc-second and a half of
    /// longitude, and south of it one an arc-second, so the upper tile's
    /// middle is in one band of posts and the lower tile's in the other.
    private static let northOfFifty = VectorTileAddress(z: 14, x: 9056, y: 5556)
    private static let southOfFifty = VectorTileAddress(z: 14, x: 9056, y: 5557)

    @Test("a row is smoothed by its own latitude's posts, which change across the 50th parallel")
    func rowsAreSmoothedByTheirOwnBand() {
        let north = ReliefHeights.frame(of: Self.northOfFifty)
        let south = ReliefHeights.frame(of: Self.southOfFifty)
        let above = ReliefHeights.smoothing(ofRow: north.margin + 10, in: north)
        let below = ReliefHeights.smoothing(ofRow: north.margin + 200, in: north)
        let further = ReliefHeights.smoothing(ofRow: south.margin + 128, in: south)

        #expect(north.latitude(ofRow: north.margin + 10) > 50 && north.latitude(ofRow: north.margin + 200) < 50)
        #expect(north.latitude(ofRow: north.margin + 128) > 50, "the upper tile's middle is north of the parallel")
        #expect(above.across.isApproximatelyEqual(to: 2.427, absoluteTolerance: 0.001), "a post every 1.5 arc-seconds")
        #expect(below.across.isApproximatelyEqual(to: 1.618, absoluteTolerance: 0.001), "a post every arc-second")
        #expect(further.across == below.across, "one tile's rows south of the parallel as the next tile's")
        #expect(above.down.isApproximatelyEqual(to: below.down, absoluteTolerance: 0.02), "as deep either side")
        #expect(above.down > 2.4, "a post is deeper in samples the further from the equator")
    }

    @Test("the rows two tiles share are smoothed alike, whichever tile asks")
    func sharedRowsAreSmoothedAlike() {
        let north = ReliefHeights.frame(of: Self.northOfFifty)
        let south = ReliefHeights.frame(of: Self.southOfFifty)
        // Row for row from the top of the south tile's margin to the bottom
        // of the north tile's: the same ground.
        for step in 0..<(north.margin + south.margin) {
            let mine = ReliefHeights.smoothing(ofRow: north.margin + north.side - south.margin + step, in: north)
            let theirs = ReliefHeights.smoothing(ofRow: step, in: south)
            #expect(mine.across == theirs.across && mine.down == theirs.down, "row \(step)")
        }
        // Which is not how far the upper tile's own middle is smoothed.
        let middle = ReliefHeights.smoothing(ofRow: north.margin + north.side / 2, in: north)
        let shared = ReliefHeights.smoothing(ofRow: north.margin + north.side, in: north)
        #expect(middle.across > shared.across * 1.4)
    }

    @Test("two tiles one above the other, in different bands of posts, read the same heights where they meet")
    func neighborsAgreeAcrossAChangeOfBand() throws {
        // A ridge running north, so every row is smoothed along itself
        // across a slope that turns.
        let ridge: (Double, Double) -> Double = { latitude, longitude in
            1200 + 500 * cos(longitude * 1500) + 80 * sin(latitude * 2000)
        }
        let north = Self.northOfFifty
        let south = Self.southOfFifty
        let above = ReliefFixture.squares(under: north, height: ridge)
        let below = ReliefFixture.squares(under: south, height: ridge)
        let upper = try #require(ReliefHeights(tile: north, squares: above))
        let lower = try #require(ReliefHeights(tile: south, squares: below))

        #expect(upper.side == lower.side)
        // Three rows either side of the shared edge, on every tenth column.
        for offset in -3...2 {
            for step in stride(from: 0, to: upper.side, by: 10) {
                let mine = (upper.margin + upper.side + offset) * upper.width + upper.margin + step
                let theirs = (lower.margin + offset) * lower.width + lower.margin + step
                #expect(
                    upper.heights[mine].isApproximatelyEqual(to: lower.heights[theirs], absoluteTolerance: 0.01),
                    "column \(step), \(offset)"
                )
                #expect(
                    upper.broad[mine].isApproximatelyEqual(to: lower.broad[theirs], absoluteTolerance: 0.01),
                    "the smoothed ground, column \(step), \(offset)"
                )
            }
        }
    }

    @Test("a sample is as wide as the tile's ground divided among its samples")
    func metersPerSample() {
        let frame = ReliefHeights.frame(of: Self.alps)
        let latitude = frame.latitude(ofRow: frame.margin + frame.side / 2) * .pi / 180
        let expected = Mercator.equatorialCircumferenceMeters * cos(latitude) / Double(1 << 13) / 256
        let measured = frame.metersPerSample(atRow: frame.margin + frame.side / 2)
        #expect(measured.isApproximatelyEqual(to: expected, absoluteTolerance: 1e-6))
        #expect((12.0...13.5).contains(measured), "about thirteen metres at zoom 13 in the Alps")
    }

    // MARK: - The squares

    @Test("a tile names every square its samples and their margin reach, and no others")
    func squaresUnderATile() {
        let squares = ReliefHeights.squares(under: Self.alps)
        let frame = ReliefHeights.frame(of: Self.alps)
        let corners = [(0, 0), (frame.width - 1, 0), (0, frame.width - 1), (frame.width - 1, frame.width - 1)]
        for (column, row) in corners {
            let around = ElevationSquareGrid.posts(
                aroundLatitude: frame.latitude(ofRow: row),
                longitude: frame.longitude(ofColumn: column)
            )
            let needed = (around?.posts ?? []).map { ElevationSquareGrid.place(of: $0).square }
            #expect(needed.allSatisfy(squares.contains), "the corner at \(column), \(row)")
        }
        #expect(squares.count <= 4, "a zoom-13 tile is narrower than a square")
        #expect(squares == squares.sorted { ($0.row, $0.column) < ($1.row, $1.column) })
    }

    @Test("a tile on the antimeridian reads the squares either side of it")
    func squaresAcrossTheAntimeridian() {
        let last = (1 << 12) - 1
        let east = ReliefHeights.squares(under: VectorTileAddress(z: 12, x: last, y: 1400))
        let west = ReliefHeights.squares(under: VectorTileAddress(z: 12, x: 0, y: 1400))
        let columns = ElevationSquareGrid.columnCount
        #expect(east.contains { $0.column == columns - 1 } && east.contains { $0.column == 0 })
        #expect(west.contains { $0.column == columns - 1 } && west.contains { $0.column == 0 })
        #expect((east + west).allSatisfy { (0..<columns).contains($0.column) })
    }

    @Test("no tile wider than zoom 11 would be shaded from a screenful of squares")
    func widestShadedTile() {
        #expect(ReliefHeights.minimumZoom == 11)
        let squares = ReliefHeights.squares(under: VectorTileAddress(z: 11, x: 1097, y: 714))
        #expect(squares.count <= 12)
    }

    // MARK: - Sampling

    @Test("a slope that is a plane is sampled as that plane")
    func planeIsSampled() throws {
        let squares = ReliefFixture.squares(under: Self.alps, height: Self.plane)
        let heights = try #require(ReliefHeights(tile: Self.alps, squares: squares))
        let frame = ReliefHeights.frame(of: Self.alps)

        #expect(heights.side == 256 && heights.margin == frame.margin)
        #expect(heights.heights.count == heights.width * heights.width)
        let last = heights.margin + heights.side - 1
        for (column, row) in [(heights.margin, heights.margin), (140, 97), (last, last)] {
            let expected = Self.plane(frame.latitude(ofRow: row), frame.longitude(ofColumn: column))
            let sampled = Double(heights.heights[row * heights.width + column])
            // Each post is rounded to a metre, and a sample is the mean of a
            // few of them.
            #expect(sampled.isApproximatelyEqual(to: expected, absoluteTolerance: 0.6), "at \(column), \(row)")
        }
    }

    @Test("two tiles side by side read the same heights where they meet")
    func neighborsAgreeAcrossTheirEdge() throws {
        let rugged: (Double, Double) -> Double = { latitude, longitude in
            1500 + 600 * sin(latitude * 900) * cos(longitude * 700)
        }
        let west = Self.alps
        let east = VectorTileAddress(z: west.z, x: west.x + 1, y: west.y)
        let left = try #require(ReliefHeights(tile: west, squares: ReliefFixture.squares(under: west, height: rugged)))
        let right = try #require(ReliefHeights(tile: east, squares: ReliefFixture.squares(under: east, height: rugged)))

        #expect(left.margin == right.margin)
        // Three samples either side of the shared edge, on every tenth row.
        for offset in -3...2 {
            for row in stride(from: left.margin, to: left.margin + left.side, by: 10) {
                let mine = row * left.width + left.margin + left.side + offset
                let theirs = row * right.width + right.margin + offset
                #expect(
                    left.heights[mine].isApproximatelyEqual(to: right.heights[theirs], absoluteTolerance: 0.01),
                    "row \(row), \(offset)"
                )
                #expect(
                    left.broad[mine].isApproximatelyEqual(to: right.broad[theirs], absoluteTolerance: 0.01),
                    "the smoothed ground, row \(row), \(offset)"
                )
            }
        }
    }

    @Test("a tile over the sea, which has no squares, is level at sea level")
    func seaIsLevel() throws {
        let tile = VectorTileAddress(z: 12, x: 2000, y: 2048)
        let squares = Dictionary(
            uniqueKeysWithValues: ReliefHeights.squares(under: tile).map { ($0, ElevationSquareFile?.none) }
        )
        let heights = try #require(ReliefHeights(tile: tile, squares: squares))
        #expect(heights.heights.allSatisfy { $0 == 0 })
    }

    @Test("a tile missing one of its squares has no heights at all")
    func missingSquareIsNoAnswer() {
        var squares = ReliefFixture.squares(under: Self.alps, height: Self.plane)
        let first = ReliefHeights.squares(under: Self.alps)[0]
        squares[first] = nil
        #expect(ReliefHeights(tile: Self.alps, squares: squares) == nil)
    }

    @Test("ground Copernicus gives no height for stays without one, and is left out of its neighbors'")
    func unknownGroundStaysUnknown() throws {
        // Level ground at 800 m, with none north of the tile's middle.
        let frame = ReliefHeights.frame(of: Self.alps)
        let middle = frame.latitude(ofRow: frame.width / 2)
        let squares = ReliefFixture.squares(under: Self.alps) { latitude, _ in latitude > middle ? .nan : 800 }
        let heights = try #require(ReliefHeights(tile: Self.alps, squares: squares))
        let width = heights.width

        // A post is two and a half samples deep here, and a sample beside
        // a post with no height has none either, so the rows either side of
        // the middle are left out.
        let apart = 6
        let north = heights.heights[..<(width * (width / 2 - apart))]
        let south = heights.heights[(width * (width / 2 + apart))...]
        // Read outside the expectation, whose macro takes a key path for a
        // closure that can throw.
        let northIsUnknown = north.allSatisfy(\.isNaN)
        let smoothedNorthIsUnknown = heights.broad[..<(width * (width / 2 - apart))].allSatisfy(\.isNaN)
        #expect(northIsUnknown)
        #expect(south.allSatisfy { $0.isApproximatelyEqual(to: 800, absoluteTolerance: 0.001) })
        #expect(smoothedNorthIsUnknown, "smoothed or not")
        let smoothed = heights.broad[(width * (width / 2 + apart))...]
        #expect(smoothed.allSatisfy { $0.isApproximatelyEqual(to: 800, absoluteTolerance: 0.001) })
    }

    // MARK: - Smoothing

    @Test("smoothing leaves level ground level and takes the point off a spike")
    func smoothing() {
        let width = 21
        let sigmas = [(across: Double, down: Double)](repeating: (1.5, 1.5), count: width)
        var spike = [Float](repeating: 100, count: width * width)
        spike[10 * width + 10] = 200
        let smoothed = ReliefSmoothing.smoothed(spike, width: width, sigmas: sigmas)
        let flat = [Float](repeating: 100, count: width * width)
        let level = ReliefSmoothing.smoothed(flat, width: width, sigmas: sigmas)

        #expect(level.allSatisfy { $0.isApproximatelyEqual(to: 100, absoluteTolerance: 0.001) })
        #expect(smoothed[10 * width + 10] < 120 && smoothed[10 * width + 10] > 100)
        #expect(smoothed[10 * width + 11] > 100, "its neighbors take some of it")
        #expect(smoothed[0].isApproximatelyEqual(to: 100, absoluteTolerance: 0.001), "and nothing far off does")
        let sum = smoothed.reduce(0, +)
        #expect(sum.isApproximatelyEqual(to: 100 * Float(width * width) + 100, absoluteTolerance: 0.5))
    }

    @Test("each row is smoothed as far as it says, along itself and across the rows beside it")
    func smoothingIsEachRowsOwn() {
        let width = 31
        // A spike on row 8, which smooths little, and one on row 22, which
        // smooths far.
        var sigmas = [(across: Double, down: Double)](repeating: (0.6, 0.6), count: width)
        for row in 16..<width {
            sigmas[row] = (3, 3)
        }
        var spikes = [Float](repeating: 0, count: width * width)
        spikes[8 * width + 15] = 100
        spikes[22 * width + 15] = 100
        let smoothed = ReliefSmoothing.smoothed(spikes, width: width, sigmas: sigmas)

        #expect(smoothed[8 * width + 15] > 3 * smoothed[22 * width + 15], "the far-smoothed spike is spread thin")
        #expect(smoothed[8 * width + 19] == 0, "four samples along is past the first row's reach")
        #expect(smoothed[22 * width + 19] > 0, "and inside the second's")
        #expect(smoothed[12 * width + 15] == 0 && smoothed[26 * width + 15] > 0, "and so down the columns")
    }

    @Test("a tile short of a square reads the ground of the others, and none where the square is")
    func missingSquareLeftUnknown() throws {
        // A tile across the meridian of 13° east, which is a square's edge.
        let tile = VectorTileAddress(z: 13, x: 4391, y: 2857)
        var squares = ReliefFixture.squares(under: tile) { _, _ in 800 }
        let east = try #require(ReliefHeights.squares(under: tile).max { $0.column < $1.column })
        #expect(squares.count > 1, "the tile's ground is in more than one square")
        for square in squares.keys where square.column == east.column {
            squares[square] = nil
        }
        #expect(ReliefHeights(tile: tile, squares: squares) == nil, "not the tile's whole ground")

        let partial = try #require(ReliefHeights(tile: tile, squares: squares, leavingMissingUnknown: true))
        let row = partial.heights[(partial.width / 2 * partial.width)..<((partial.width / 2 + 1) * partial.width)]
        let known = row.prefix { !$0.isNaN }
        #expect(known.count > partial.margin && known.count < partial.width - partial.margin, "west of the meridian")
        #expect(known.allSatisfy { $0.isApproximatelyEqual(to: 800, absoluteTolerance: 0.001) })
        let rest = row.dropFirst(known.count).allSatisfy(\.isNaN)
        #expect(rest, "and nothing east of it")
    }
}
