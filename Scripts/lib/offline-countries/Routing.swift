//
//  Routing.swift
//  offline-countries
//
//  An area's trail graph: the regions of the routing archive
//  (`SquareArchive.routing`, one z12 tile of `RoutingGraphArchive` a region)
//  within a margin of the area's outline, so a line there is matched, warned
//  about at its junctions and routed on the device with no signal.
//  SquareSet.swift says how they are copied, and that a region with no ways is
//  written as an empty `TrailGraphSquareFile`.
//
//  **The margin is the heights'**: a line is followed or drawn on the
//  downloaded map, which reaches a few kilometres past the outline.
//
//  **Covered on a grid of latitude and longitude, then as regions.** The
//  regions are slippy-map tiles, but the outline is walked on a finer grid of
//  degrees (`SquareCover`), which grows the margin row by row at each row's own
//  latitude, takes in every square an edge crosses and goes on round the
//  antimeridian. Each run of squares it covers is then every region its box
//  meets. The map's own cover (`TileCoverage`) grows its margin at the area's
//  middle latitude and takes in only the tiles of the outline's corners, which
//  could miss a sliver a region wide.
//

import Foundation

enum RoutingRegions {
    /// How far round an area's outline its regions reach, in kilometres.
    static let defaultMarginKilometers = 5.0

    /// The grid the outline is walked on: squares of a thirty-second of a
    /// degree, narrower than a region everywhere, so the regions a run of
    /// them meets reach past the margin by less than a square.
    static let cover = SquareCover(perDegree: 32)

    /// The zoom of the archive's tiles: the provider's regions'.
    static var zoom: Int { SquareArchive.routing.zoom }

    /// Every region a square of the cover meets, where the cover is every
    /// square with its middle inside `rings`, every square an edge of them
    /// passes through, and every square within `marginKilometers` of those.
    /// Row by row from the north, west to east.
    static func regions(rings: [Ring], marginKilometers: Double) -> [TrailGraphSquare] {
        let rows = cover.grown(cover.inside(rings), by: marginKilometers)
        let size = 1 << zoom
        let perDegree = Double(cover.perDegree)
        var columnsByRow: [Int: [ClosedRange<Int>]] = [:]
        for (row, runs) in rows {
            let north = tileRow(Double(row + 1) / perDegree - 90, size: size)
            let south = tileRow(Double(row) / perDegree - 90, size: size)
            let top = clamped(Int(north.rounded(.down)), size: size)
            let bottom = clamped(max(Int(south.rounded(.up)) - 1, top), size: size)
            for run in runs {
                let west = tileColumn(Double(run.lowerBound) / perDegree - 180, size: size)
                let east = tileColumn(Double(run.upperBound + 1) / perDegree - 180, size: size)
                let first = clamped(Int(west.rounded(.down)), size: size)
                let last = clamped(max(Int(east.rounded(.up)) - 1, first), size: size)
                for y in top...bottom { columnsByRow[y, default: []].append(first...last) }
            }
        }
        return columnsByRow.keys.sorted().flatMap { y in
            TileCoverage.merged(columnsByRow[y] ?? []).flatMap { run in run.map { TrailGraphSquare(x: $0, y: y) } }
        }
    }

    /// West, south, east and north of `regions`, in degrees: the whole width
    /// of the world where they wrap round the antimeridian.
    static func bounds(of regions: [TrailGraphSquare]) -> (west: Double, south: Double, east: Double, north: Double) {
        let size = 1 << zoom
        let columns = regions.map(\.x)
        let rows = regions.map(\.y)
        let wraps = columns.contains(0) && columns.contains(size - 1)
        let west = wraps ? 0 : columns.min() ?? 0
        let east = wraps ? size : (columns.max() ?? 0) + 1
        return (
            TileCoverage.longitude(ofColumn: west, size: size),
            TileCoverage.latitude(ofRowEdge: (rows.max() ?? 0) + 1, size: size),
            TileCoverage.longitude(ofColumn: east, size: size),
            TileCoverage.latitude(ofRowEdge: rows.min() ?? 0, size: size)
        )
    }

    /// Where `longitude` falls among the columns of a map `size` tiles wide.
    private static func tileColumn(_ longitude: Double, size: Int) -> Double {
        (longitude + 180) / 360 * Double(size)
    }

    /// Where `latitude` falls among the rows, from the north, of a map
    /// `size` tiles tall: past the latitude the map stops at, on its edge.
    private static func tileRow(_ latitude: Double, size: Int) -> Double {
        let limit = TrailGraphSquareGrid.latitudeLimit
        let radians = min(max(latitude, -limit), limit) * .pi / 180
        return (1 - log(tan(radians) + 1 / cos(radians)) / .pi) / 2 * Double(size)
    }

    private static func clamped(_ index: Int, size: Int) -> Int {
        min(max(index, 0), size - 1)
    }
}

extension SquareSet {
    static let routing = SquareSet(
        archive: .routing,
        defaultMarginKilometers: RoutingRegions.defaultMarginKilometers,
        contents: "with ways",
        checkedSquares: 400,
        cover: { rings, margin in
            let regions = RoutingRegions.regions(rings: rings, marginKilometers: margin)
            return SquareCovering(
                names: regions.map(RoutingGraphArchive.squareName(for:)),
                bounds: RoutingRegions.bounds(of: regions)
            )
        },
        blank: { _ in Array(TrailGraphSquareFile(ways: []).encoded()) },
        isReadable: { bytes, _, _ in (try? TrailGraphSquareFile(decoding: bytes)) != nil }
    )
}
