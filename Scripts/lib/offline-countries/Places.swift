//
//  Places.swift
//  offline-countries
//
//  An area's places: the squares of the places archive (`SquareArchive.places`,
//  one degree square of `PlaceSquareGrid` a tile) that lie within a margin of
//  the area's outline, copied out of the archive the tile server lists, so a
//  place search there (*Search this area*, *Places Around Trail*, *Add Place*,
//  *Places Nearby*) is answered on the device with no signal, and Overpass is
//  never asked.
//
//  **Copied, never rebuilt from an extract of the area.** A square of the
//  planet's build holds every place whose box reaches into it, whole,
//  wherever the rest of it lies; one built from an extract would leave out a
//  campsite whose fence runs over the border, and nothing on screen would say
//  so. So each square here is the square the server sends.
//
//  **Every square the file covers is a tile of it.** The planet's archive has
//  no tile for a square with no places, and the server answers it with a 204,
//  which the app reads as *nothing here* because the archive is the whole
//  world. A file of part of the world cannot say that by leaving a tile out,
//  so each square it covers that the archive has no tile for is written as an
//  empty `PlaceSquareFile`, the same few bytes for every one of them. A square
//  the file has no tile for is one it says nothing about, and the app asks the
//  server for it as it did before there were downloads.
//
//  **The margin is a search's reach past the map.** A search is about the map
//  on screen, which the download draws a few kilometres past the outline, and
//  reaches up to ten kilometres from its middle
//  (`TrailPointQuery.maximumRadiusMeters`), so a search from anywhere on the
//  downloaded map reads only squares of the file.
//
//  **Covered on a finer grid, then as squares.** A square is a degree, and
//  the cover (`SquareCover`) grows a margin by whole squares of the grid it
//  walks, so walked on the places' own grid any margin at all would take in
//  every square round the area, a degree wide: Liechtenstein's one square and
//  the eight round it, rather than the two its margin reaches. So the outline
//  is walked on a grid of a thirty-second of a degree, as the trail graph's
//  is (Routing.swift), and each run of it is then every square it lies in,
//  which reaches past the margin by less than one of those.
//

import Foundation

enum PlaceSquares {
    /// How far round an area's outline its squares reach, in kilometres: the
    /// map's own 3 km and a search's 10 km, and a little over.
    static let defaultMarginKilometers = 15.0

    /// The grid the outline is walked on: squares of a thirty-second of a
    /// degree, whose rows and columns run as `PlaceSquareGrid`'s do, so each
    /// lies in one square of it.
    static let cover = SquareCover(perDegree: 32)

    /// `PlaceSquareGrid`'s own squares, which the file's bounds are of.
    static let grid = SquareCover(perDegree: PlaceSquareGrid.squaresPerDegree)

    /// Every square a square of the cover lies in, where the cover is every
    /// square with its middle inside `rings`, every square an edge of them
    /// passes through, and every square within `marginKilometers` of those.
    /// Row by row from the south, west to east.
    static func squares(rings: [Ring], marginKilometers: Double) -> [PlaceSquare] {
        let step = cover.perDegree / grid.perDegree
        var columnsByRow: [Int: [ClosedRange<Int>]] = [:]
        for (row, runs) in cover.grown(cover.inside(rings), by: marginKilometers) {
            for run in runs {
                columnsByRow[row / step, default: []].append((run.lowerBound / step)...(run.upperBound / step))
            }
        }
        return columnsByRow.keys.sorted().flatMap { row in
            TileCoverage.merged(columnsByRow[row] ?? []).flatMap { run in run.map { PlaceSquare(row: row, column: $0) } }
        }
    }

    /// West, south, east and north of `squares`, in degrees: the whole width
    /// of the world where they wrap round the antimeridian.
    static func bounds(of squares: [PlaceSquare]) -> (west: Double, south: Double, east: Double, north: Double) {
        grid.bounds(of: squares.map { SquareCover.Square(row: $0.row, column: $0.column) })
    }
}

extension SquareSet {
    static let places = SquareSet(
        archive: .places,
        defaultMarginKilometers: PlaceSquares.defaultMarginKilometers,
        contents: "with places",
        checkedSquares: nil,
        cover: { rings, margin in
            let squares = PlaceSquares.squares(rings: rings, marginKilometers: margin)
            return SquareCovering(names: squares.map(PlaceSquareGrid.recordName(for:)), bounds: PlaceSquares.bounds(of: squares))
        },
        blank: { _ in Array(PlaceSquareFile(places: []).encoded()) },
        isReadable: { bytes, _, _ in (try? PlaceSquareFile(decoding: bytes)) != nil }
    )
}
