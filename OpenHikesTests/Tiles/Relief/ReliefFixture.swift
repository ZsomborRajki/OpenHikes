//
//  ReliefFixture.swift
//  OpenHikesTests
//
//  Ground a relief suite can state: elevation squares whose every post is
//  worked out from where it is, so the heights a tile samples can be worked
//  out again from the same rule, and heights written straight onto a tile's
//  grid where a suite is about the light or the lines and not the sampling.
//

import Foundation
@testable import OpenHikes

nonisolated enum ReliefFixture {
    // swiftlint:disable no_magic_numbers
    /// A tile over the Berchtesgaden Alps, where the app's own reference
    /// hike is: the 1" band, so a square is 450 posts each way.
    static let alps = VectorTileAddress(z: 13, x: 4390, y: 2857)
    // swiftlint:enable no_magic_numbers

    /// The squares under `tile`, every post's height `height` of its
    /// latitude and longitude in degrees, rounded to a metre as a square
    /// holds one: `nan` for a post with no height.
    static func squares(
        under tile: VectorTileAddress,
        height: (_ latitude: Double, _ longitude: Double) -> Double
    ) -> [ElevationSquare: ElevationSquareFile?] {
        var squares: [ElevationSquare: ElevationSquareFile?] = [:]
        for square in ReliefHeights.squares(under: tile) {
            squares[square] = .some(file(of: square, height: height))
        }
        return squares
    }

    static func file(
        of square: ElevationSquare,
        height: (_ latitude: Double, _ longitude: Double) -> Double
    ) -> ElevationSquareFile {
        let rows = ElevationSquareGrid.rowsPerSquare
        let columns = ElevationSquareGrid.columnsPerSquare(row: square.row)
        let perDegree = Double(columns * ElevationSquareGrid.squaresPerDegree)
        var heights: [Int16] = []
        heights.reserveCapacity(rows * columns)
        for row in 0..<rows {
            let latitude = 90 - Double(square.row * rows + row) / Double(ElevationSquareGrid.postsPerDegreeOfLatitude)
            for column in 0..<columns {
                let longitude = Double(square.column * columns + column) / perDegree - 180
                let meters = height(latitude, longitude)
                heights.append(meters.isNaN ? ElevationSquareFile.unknown : Int16(meters.rounded()))
            }
        }
        return ElevationSquareFile(rows: rows, columns: columns, heights: heights)
    }

    /// A hillside facing the south-east all over, away from the light: a
    /// kilometre and a half up, falling 20,000 m a degree each way, steep
    /// enough that every sample of a tile on it is in shadow.
    static func hillside(_ latitude: Double, _ longitude: Double) -> Double {
        // swiftlint:disable:next no_magic_numbers
        1500 + (latitude - 47.9) * 20_000 - (longitude - 13.36) * 14_000
    }

    /// A library of squares that holds `squares` on its server, and keeps
    /// what it reads in a directory of the case's own: with the database it
    /// asks, for a case to count what was asked and change what is held.
    static func library(
        holding squares: [ElevationSquare: ElevationSquareFile?] = [:]
    ) -> (library: ElevationSquareLibrary, database: StubTrailCellDatabase) {
        var cells: [String: TrailCellFetch.Cell] = [:]
        for (square, file) in squares {
            cells[ElevationSquareGrid.recordName(for: square)] = file.map { .found($0.encoded()) } ?? .absent
        }
        let database = StubTrailCellDatabase(cells: cells)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("relief-squares-\(UUID().uuidString)", isDirectory: true)
        return (ElevationSquareLibrary(database: database, directory: directory), database)
    }

    /// Heights on a tile's own grid, `height` of each sample's column and
    /// row, the margin's first being 0: ground thirty metres a sample
    /// across, as a tile of zoom 13 in the Alps is.
    static func heights(
        tile: VectorTileAddress = alps,
        side: Int = 32,
        margin: Int = 4,
        metersPerSample: Float = 30,
        height: (_ column: Int, _ row: Int) -> Float
    ) -> ReliefHeights {
        let width = side + 2 * margin
        var heights: [Float] = []
        heights.reserveCapacity(width * width)
        for row in 0..<width {
            for column in 0..<width {
                heights.append(height(column, row))
            }
        }
        return ReliefHeights(
            tile: tile,
            side: side,
            margin: margin,
            heights: heights,
            // Smoothed no further: the suites that use these are about one
            // surface's light and lines.
            broad: heights,
            metersPerSample: [Float](repeating: metersPerSample, count: width)
        )
    }
}
