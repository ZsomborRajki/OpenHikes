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

    @Test("the margin has room for the smoothing and for the picture's own scaling")
    func marginHoldsTheSmoothing() {
        for zoom in 11...18 {
            let tile = VectorTileAddress(z: zoom, x: (1 << zoom) / 2 + 3, y: (1 << zoom) / 3)
            let frame = ReliefHeights.frame(of: tile)
            let sigma = ReliefHeights.smoothing(in: frame)
            let reach = ReliefSmoothing.reach(sigma: max(sigma.across, sigma.down)) + ReliefSmoothing.broadReach
            #expect(frame.margin - ReliefHeights.pictureMargin >= reach)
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
        var spike = [Float](repeating: 100, count: width * width)
        spike[10 * width + 10] = 200
        let smoothed = ReliefSmoothing.smoothed(spike, width: width, across: 1.5, down: 1.5)
        let level = ReliefSmoothing.smoothed(
            [Float](repeating: 100, count: width * width),
            width: width,
            across: 1.5,
            down: 1.5
        )

        #expect(level.allSatisfy { $0.isApproximatelyEqual(to: 100, absoluteTolerance: 0.001) })
        #expect(smoothed[10 * width + 10] < 120 && smoothed[10 * width + 10] > 100)
        #expect(smoothed[10 * width + 11] > 100, "its neighbors take some of it")
        #expect(smoothed[0].isApproximatelyEqual(to: 100, absoluteTolerance: 0.001), "and nothing far off does")
        let sum = smoothed.reduce(0, +)
        #expect(sum.isApproximatelyEqual(to: 100 * Float(width * width) + 100, absoluteTolerance: 0.5))
    }
}
