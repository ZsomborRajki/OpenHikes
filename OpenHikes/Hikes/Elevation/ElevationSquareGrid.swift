//
//  ElevationSquareGrid.swift
//  OpenHikes
//
//  The elevation squares: which square a height is in, where in it, and how a
//  height between four posts is read. Also compiled by
//  `Scripts/trail-cells.sh`: imports Foundation only.
//
//  - **The posts are Copernicus' own (GLO-30), never resampled.** Its tiles are
//    a degree each way, a grid of heights measured at points, the first exactly
//    on the north-west corner. Southward there is a post every arc-second, and
//    in longitude as many to a degree as the band of latitude keeps
//    (``ElevationSquareGrid/postsPerDegreeOfLongitude(tileSouth:)``), so that
//    posts stay about 30 m apart.
//  - **A square is an eighth of a degree**: 450 rows of posts by an eighth of
//    its band's columns, 450 at the equator and 45 beside the poles. About 14
//    by 9 km at 47°N, so a 20 km trail reads two to four. Packed, about 100 KB
//    in the Alps and 30 KB on a plain. The world is 1,464,930 squares and 66.4
//    GB. A square of sea is not in the archive.
//  - **Rows count from the North Pole and columns east from the antimeridian**,
//    as Copernicus' do. So a degree tile is 8 × 8 squares at a multiple of
//    eight, which are one run of tile ids in the archive (``SquareArchive``),
//    and the build can write it in order.
//

import Foundation

/// One square: rows from the North Pole, columns east from the antimeridian.
nonisolated struct ElevationSquare: Hashable, Sendable {
    var row: Int
    var column: Int
}

/// One post: rows from the North Pole, an arc-second apart, and columns east
/// from the antimeridian at the spacing of the row's band.
nonisolated struct ElevationPost: Hashable, Sendable {
    var row: Int
    var column: Int
}

nonisolated enum ElevationSquareGrid {
    /// The generation of the files the squares hold, in every square's name and
    /// in the archive's entry in the server's manifest. A file an installed
    /// build would read wrong goes up as the next one, beside it.
    static let generation = 1

    static let squaresPerDegree = 8

    /// One an arc-second, in every band.
    static let postsPerDegreeOfLatitude = 3600

    static var rowsPerSquare: Int { postsPerDegreeOfLatitude / squaresPerDegree }

    /// The squares' counts and names only: these rows count south from the
    /// North Pole, unlike the other grids'.
    static let grid = DegreeGrid(squaresPerDegree: squaresPerDegree)

    static var rowCount: Int { grid.rowCount }
    static var columnCount: Int { grid.columnCount }

    /// Rows of posts from pole to pole. The South Pole's own row is no tile's:
    /// the southernmost tiles stop an arc-second short of it.
    static var postRowCount: Int { Int(halfTurnDegrees) * postsPerDegreeOfLatitude }

    /// Posts in a degree of longitude, in the band of the Copernicus tile whose
    /// southern edge is at `tileSouth` degrees: one an arc-second to 50°, then
    /// one every 1½, 2, 3, 5 and 10 arc-seconds, as Copernicus' product
    /// handbook has it. A band is named by its edge nearer the equator, so the
    /// tiles from 50° to 51° north and from 50° to 51° south are both in the
    /// 1½" band. The build holds every tile to this.
    static func postsPerDegreeOfLongitude(tileSouth: Int) -> Int {
        let equatorward = tileSouth >= 0 ? tileSouth : -(tileSouth + 1)
        return Band.all.last { $0.from <= equatorward }?.posts ?? postsPerDegreeOfLatitude
    }

    /// The latitude each band starts at, poleward from the equator, and its
    /// posts to a degree of longitude.
    private enum Band {
        static let fromFifty = 50
        static let fromSixty = 60
        static let fromSeventy = 70
        static let fromEighty = 80
        static let fromEightyFive = 85
        static let postsFromFifty = 2400
        static let postsFromSixty = 1800
        static let postsFromSeventy = 1200
        static let postsFromEighty = 720
        static let postsFromEightyFive = 360

        static let all: [(from: Int, posts: Int)] = [
            (0, postsPerDegreeOfLatitude),
            (fromFifty, postsFromFifty),
            (fromSixty, postsFromSixty),
            (fromSeventy, postsFromSeventy),
            (fromEighty, postsFromEighty),
            (fromEightyFive, postsFromEightyFive),
        ]
    }

    static func tileSouth(ofSquareRow row: Int) -> Int {
        Int(quarterTurnDegrees) - 1 - row / squaresPerDegree
    }

    static func tileSouth(ofPostRow row: Int) -> Int {
        Int(quarterTurnDegrees) - 1 - row / postsPerDegreeOfLatitude
    }

    static func columnsPerSquare(row: Int) -> Int {
        postsPerDegreeOfLongitude(tileSouth: tileSouth(ofSquareRow: row)) / squaresPerDegree
    }

    /// The square a post is in, and its index there, row by row from the
    /// square's north-west post.
    static func place(of post: ElevationPost) -> (square: ElevationSquare, index: Int) {
        let row = post.row / rowsPerSquare
        let columns = columnsPerSquare(row: row)
        return (
            ElevationSquare(row: row, column: post.column / columns),
            (post.row % rowsPerSquare) * columns + post.column % columns
        )
    }

    private static let quarterTurnDegrees: Double = 90
    private static let halfTurnDegrees: Double = 180
    private static let fullTurnDegrees: Double = 360
}

// MARK: - Reading a height

nonisolated extension ElevationSquareGrid {
    /// The posts a height is read from: the two either side of the point on the
    /// row at or north of it, and the two on the next row south, with how far
    /// it is along each. The height is the plane between the four: along each
    /// row, and then between the two. The rows are spaced differently where the
    /// band changes, across the 50°, 60°, 70°, 80° and 85° parallels, and the
    /// four posts can be in up to four squares.
    struct Neighborhood: Equatable, Sendable {
        var northWest: ElevationPost
        var northEast: ElevationPost
        var southWest: ElevationPost
        var southEast: ElevationPost
        /// 0 to 1, east of the western post on the northern row.
        var northEastward: Double
        /// The same on the southern row, which can be spaced otherwise.
        var southEastward: Double
        /// 0 to 1, south of the northern row.
        var southward: Double

        var posts: [ElevationPost] { [northWest, northEast, southWest, southEast] }

        /// The height, given each post's: `nil` when any of the four has none.
        func height(_ post: (ElevationPost) -> Double?) -> Double? {
            guard let northWestHeight = post(northWest), let northEastHeight = post(northEast),
                  let southWestHeight = post(southWest), let southEastHeight = post(southEast)
            else { return nil }
            let north = northWestHeight + (northEastHeight - northWestHeight) * northEastward
            let south = southWestHeight + (southEastHeight - southWestHeight) * southEastward
            return north + (south - north) * southward
        }
    }

    /// The four posts around a point, or `nil` for a coordinate that is no
    /// place on the Earth.
    static func posts(aroundLatitude latitude: Double, longitude: Double) -> Neighborhood? {
        guard latitude.isFinite, longitude.isFinite, abs(latitude) <= quarterTurnDegrees else { return nil }
        let position = (quarterTurnDegrees - latitude) * Double(postsPerDegreeOfLatitude)
        let lastRow = postRowCount - 1
        let north = min(Int(position.rounded(.down)), lastRow)
        let south = min(north + 1, lastRow)
        let northColumns = columns(ofPostRow: north, atLongitude: longitude)
        let southColumns = columns(ofPostRow: south, atLongitude: longitude)
        return Neighborhood(
            northWest: ElevationPost(row: north, column: northColumns.west),
            northEast: ElevationPost(row: north, column: northColumns.east),
            southWest: ElevationPost(row: south, column: southColumns.west),
            southEast: ElevationPost(row: south, column: southColumns.east),
            northEastward: northColumns.eastward,
            southEastward: southColumns.eastward,
            southward: min(max(position - Double(north), 0), 1)
        )
    }

    /// The two columns of posts either side of `longitude` on a row, and how
    /// far east of the first it is. The last column's neighbor to the east is
    /// the first, across the antimeridian.
    private static func columns(
        ofPostRow row: Int,
        atLongitude longitude: Double
    ) -> (west: Int, east: Int, eastward: Double) {
        let perDegree = postsPerDegreeOfLongitude(tileSouth: tileSouth(ofPostRow: row))
        let count = Int(fullTurnDegrees) * perDegree
        var position = ((longitude + halfTurnDegrees) * Double(perDegree))
            .truncatingRemainder(dividingBy: Double(count))
        if position < 0 { position += Double(count) }
        let west = min(Int(position.rounded(.down)), count - 1)
        return (west, (west + 1) % count, min(max(position - Double(west), 0), 1))
    }
}

// MARK: - Names

nonisolated extension ElevationSquareGrid {
    private static var namePrefix: String { "elevation\(generation)" }

    /// `elevation1_<row>_<column>`: a storage contract with every installed
    /// build.
    static func recordName(for square: ElevationSquare) -> String {
        DegreeGrid.name(prefix: namePrefix, square.row, square.column)
    }

    /// The square named `name`, or `nil` for a name that is not one of this
    /// generation's.
    static func square(named name: String) -> ElevationSquare? {
        grid.square(named: name, prefix: namePrefix).map { ElevationSquare(row: $0.row, column: $0.column) }
    }
}
