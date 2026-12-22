//
//  Trails.swift
//  offline-countries
//
//  An area's day hikes: the squares of the Community tab's trails archive
//  (`SquareArchive.trails`, one quarter-degree square of `TrailCellGrid` a
//  tile) that lie within a margin of the area's outline, copied out of the
//  archive the tile server lists, so a search there is answered on the device
//  with no signal.
//
//  **Copied, never rebuilt from an extract of the area.** A square of the
//  planet's build holds every route filed under it, whole, wherever the route
//  runs; one built from an extract would leave out a route that runs out of
//  the area, and nothing on screen would say so. So each square here is the
//  square the server sends.
//
//  **Every square the file covers is a tile of it.** The planet's archive has
//  no tile for a square with no routes, and the server answers it with a 204,
//  which the app reads as *nothing here* because the archive is the whole
//  world. A file of part of the world cannot say that by leaving a tile out,
//  so each square it covers that the archive has no tile for is written as an
//  empty `TrailCellFile`, the same few bytes for every one of them. A square
//  the file has no tile for is one it says nothing about, and the app asks
//  the server for it as it did before there were downloads.
//
//  **A wide margin**, much wider than the map's, because the squares are
//  small beside a map and a search near a border reaches over it: a search
//  of the map up to the margin, less the ten kilometres a search reads round
//  the map it is about (`TrailCellGrid.reachMeters`), from the outline is
//  answered from the file alone.
//

import Foundation

enum TrailSquares {
    /// How far round an area's outline its squares reach, in kilometres.
    static let defaultMarginKilometers = 50.0

    /// `TrailCellGrid`'s squares, whose rows run from the South Pole as the
    /// cover's do.
    static let cover = SquareCover(perDegree: TrailCellGrid.cellsPerDegree)

    /// Every square with its middle inside `rings`, every square an edge of
    /// them passes through, and every square within `marginKilometers` of
    /// those.
    static func squares(rings: [Ring], marginKilometers: Double) -> [TrailCell] {
        cover.squares(rings: rings, marginKilometers: marginKilometers).map { TrailCell(row: $0.row, column: $0.column) }
    }

    /// West, south, east and north of `squares`, in degrees: the whole width
    /// of the world where they wrap round the antimeridian.
    static func bounds(of squares: [TrailCell]) -> (west: Double, south: Double, east: Double, north: Double) {
        cover.bounds(of: squares.map { SquareCover.Square(row: $0.row, column: $0.column) })
    }
}

extension SquareSet {
    static let trails = SquareSet(
        archive: .trails,
        defaultMarginKilometers: TrailSquares.defaultMarginKilometers,
        contents: "with routes",
        checkedSquares: nil,
        cover: { rings, margin in
            let squares = TrailSquares.squares(rings: rings, marginKilometers: margin)
            return SquareCovering(names: squares.map(TrailCellGrid.recordName(for:)), bounds: TrailSquares.bounds(of: squares))
        },
        blank: { _ in Array(TrailCellFile(relations: []).encoded()) },
        isReadable: { bytes, _, _ in (try? TrailCellFile(decoding: bytes)) != nil }
    )
}
