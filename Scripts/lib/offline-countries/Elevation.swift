//
//  Elevation.swift
//  offline-countries
//
//  An area's heights: the squares of the elevation archive
//  (`SquareArchive.elevation`, one eighth-of-a-degree square of
//  `ElevationSquareGrid` a tile) that lie within a margin of the area's
//  outline, copied out of the archive the tile server lists, so a line drawn,
//  found or imported there is given heights on the device with no signal.
//
//  **Copied, never rebuilt.** Each square is the square the server sends, so
//  a height read offline is the height read online, post for post.
//
//  **Every square the file covers is a tile of it.** The world's archive has
//  no tile for a square that is sea level throughout, and the server answers
//  it with a 204, which the app reads as sea because the archive is the whole
//  world. A file of part of the world cannot say that by leaving a tile out,
//  so each such square is written as a square of posts at 0 m, of its row's
//  size: the same few hundred bytes for every square of a band of latitude.
//  A square the file has no tile for is one it says nothing about, and the
//  app asks the server for it as it did before there were downloads.
//
//  **The margin is the map's and a little more.** A height is wanted where a
//  line can be drawn or followed on the downloaded map, which reaches a few
//  kilometres past the outline, and a square is the unit: every square within
//  the margin is there whole, so a line along a border keeps its heights a
//  square or so past it. Unlike the day hikes', the margin is not wide: the
//  heights are a tenth of an area's map in the mountains, and a wide margin
//  round a small country would be more than the country.
//

import Foundation

enum ElevationSquares {
    /// How far round an area's outline its squares reach, in kilometres.
    static let defaultMarginKilometers = 5.0

    /// `ElevationSquareGrid`'s squares, counted from the South Pole as the
    /// cover counts them. The grid counts its rows from the North Pole.
    static let cover = SquareCover(perDegree: ElevationSquareGrid.squaresPerDegree)

    /// Every square with its middle inside `rings`, every square an edge of
    /// them passes through, and every square within `marginKilometers` of
    /// those.
    static func squares(rings: [Ring], marginKilometers: Double) -> [ElevationSquare] {
        cover.squares(rings: rings, marginKilometers: marginKilometers).map(square(of:))
    }

    /// The grid's square of a square of the cover: the same one, its row
    /// counted from the other pole.
    static func square(of square: SquareCover.Square) -> ElevationSquare {
        ElevationSquare(row: ElevationSquareGrid.rowCount - 1 - square.row, column: square.column)
    }

    /// West, south, east and north of `squares`, in degrees.
    static func bounds(of squares: [ElevationSquare]) -> (west: Double, south: Double, east: Double, north: Double) {
        cover.bounds(of: squares.map { SquareCover.Square(row: ElevationSquareGrid.rowCount - 1 - $0.row, column: $0.column) })
    }

    /// A square of `row` that is sea level throughout, as the app reads one:
    /// every post at 0 m. The world's archive holds none of these.
    static func seaLevel(row: Int) -> ElevationSquareFile {
        let columns = ElevationSquareGrid.columnsPerSquare(row: row)
        let rows = ElevationSquareGrid.rowsPerSquare
        return ElevationSquareFile(rows: rows, columns: columns, heights: Array(repeating: 0, count: rows * columns))
    }
}

extension SquareSet {
    static let elevation = SquareSet(
        archive: .elevation,
        defaultMarginKilometers: ElevationSquares.defaultMarginKilometers,
        contents: "above sea level",
        checkedSquares: 400,
        cover: { rings, margin in
            let squares = ElevationSquares.squares(rings: rings, marginKilometers: margin)
            return SquareCovering(
                names: squares.map(ElevationSquareGrid.recordName(for:)),
                bounds: ElevationSquares.bounds(of: squares)
            )
        },
        // A tile's row is its square's (`SquareArchive.tile(named:)`).
        blank: { tile in Array(ElevationSquares.seaLevel(row: tile.y).encoded()) },
        isReadable: { bytes, tile, isBlank in
            guard let file = try? ElevationSquareFile(decoding: bytes) else { return false }
            return file.rows == ElevationSquareGrid.rowsPerSquare
                && file.columns == ElevationSquareGrid.columnsPerSquare(row: tile.y)
                && (!isBlank || file.isSeaLevel)
        }
    )
}
