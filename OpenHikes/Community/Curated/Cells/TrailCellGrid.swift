//
//  TrailCellGrid.swift
//  OpenHikes
//
//  The squares OpenStreetMap's hiking routes are filed in ahead of time, what
//  each is called, and which of them a search has to read. ``TrailCellLibrary``
//  reads them, ``TrailCellFile`` is what one holds and ``SquareArchive`` where
//  it is kept.
//
//  A quarter of a degree is about 28 km tall and, at 47°N, 19 km wide. On
//  2026-11-13 the world's 159,165 day hikes filled 11,242 such squares, four in
//  the median one and 1,634 in the busiest.
//
//  **A route is filed once, under the square that holds the center of its
//  bounding box.** Filed under every square it touches, Hungary was half as
//  large again, and a search of the Pilis hills downloaded 499 KB instead of
//  351. So a route can reach out of its square, and a search reads every square
//  within ``reachMeters``.
//
//  **Compiled twice**, by the app and by the tool `Scripts/trail-cells.sh`
//  builds, so the two cannot disagree. That is why this file imports Foundation
//  alone, says `nonisolated` on every declaration and has a great-circle
//  distance of its own, which `TrailCellGridTests` holds to `RouteGeometry`'s.
//

import Foundation

/// One square of the grid: a quarter of a degree each way.
nonisolated struct TrailCell: Hashable, Sendable {
    /// Counted north from the south pole, so that no square's name carries a
    /// sign.
    var row: Int
    /// Counted east from the antimeridian.
    var column: Int
}

/// A south/west/north/east box in degrees: a route's extent, or an area
/// searched.
///
/// `Codable` for ``CuratedTrailStore``, whose files on installed phones name
/// these four fields.
nonisolated struct TrailCellBounds: Codable, Hashable, Sendable {
    var south: Double
    var west: Double
    var north: Double
    var east: Double
}

/// Where the squares are, and what they are called.
nonisolated enum TrailCellGrid {
    /// The generation of ``TrailCellFile`` the squares hold, which every
    /// square's name carries. A file an installed build cannot read goes up as
    /// the next one, beside the old.
    static let generation = 1

    /// How many squares a degree is cut into, each way.
    static let cellsPerDegree = 4

    /// The widest a route's bounding box may be, corner to corner in meters,
    /// and still be filed. ``CuratedTrailQuery/maximumSpanMeters`` is this
    /// value, and has the measurement. Spelled here because ``reachMeters``
    /// rests on it.
    static let maximumRouteSpanMeters: Double = 20_000

    /// The most members a relation may have and still be filed:
    /// ``CuratedTrailQuery/maximumMemberCount`` is this value.
    static let maximumMemberCount = 500

    /// How far outside the map it is about a search reads squares, in meters:
    /// half of ``maximumRouteSpanMeters``, the furthest a filed route's center
    /// can stand from any point on it, and a twentieth more for the flat
    /// arithmetic ``cells(reaching:)`` does.
    static let reachMeters: Double = maximumRouteSpanMeters / 2 * reachSlack

    private static let reachSlack = 1.05

    /// Ground meters in a degree, for turning ``reachMeters`` into degrees.
    /// Below the real figure at every latitude, so that a mistake reads a
    /// square too many and never one too few.
    private static let metersPerDegree: Double = 110_000

    /// The smallest cosine a longitude reach is divided by, which keeps the
    /// arithmetic finite near a pole. ``TrailCellLibrary`` declines a search
    /// that would read that many squares.
    private static let minimumCosine = 0.01

    private static let halfTurnDegrees: Double = 180
    private static let quarterTurnDegrees: Double = 90

    /// The degree grid the squares are cut on.
    static let grid = DegreeGrid(squaresPerDegree: cellsPerDegree)

    static var rowCount: Int { grid.rowCount }
    static var columnCount: Int { grid.columnCount }
}

// MARK: - Which square

nonisolated extension TrailCellGrid {
    /// The square that holds a point. Any longitude is taken, however many
    /// times it has wrapped, and the north pole belongs to the last row.
    static func cell(containingLatitude latitude: Double, longitude: Double) -> TrailCell {
        TrailCell(row: grid.row(ofLatitude: latitude), column: grid.column(ofLongitude: longitude))
    }

    /// The squares that can hold a route with a point inside `box`: every one
    /// within ``reachMeters`` of it. Empty for a box that is not one.
    ///
    /// `box` is one ``CuratedTrailQuery/searchBoxes(for:)`` has split, so its
    /// `east` is never west of its `west`. The reach can still carry it across
    /// the antimeridian, and the columns wrap.
    static func cells(reaching box: TrailCellBounds) -> [TrailCell] {
        guard box.south.isFinite, box.west.isFinite, box.north.isFinite, box.east.isFinite,
              box.south <= box.north, box.west <= box.east
        else { return [] }
        let latitudeReach = reachMeters / metersPerDegree
        let south = max(-quarterTurnDegrees, box.south - latitudeReach)
        let north = min(quarterTurnDegrees, box.north + latitudeReach)
        // The poleward edge, where the reach is the most degrees of longitude.
        let poleward = max(abs(south), abs(north))
        let longitudeReach = reachMeters
            / (metersPerDegree * max(cos(poleward * .pi / halfTurnDegrees), minimumCosine))
        return grid.squares(
            south: south,
            west: box.west - longitudeReach,
            north: north,
            east: box.east + longitudeReach
        ) { TrailCell(row: $0, column: $1) }
    }
}

// MARK: - What a square is called

nonisolated extension TrailCellGrid {
    private static var namePrefix: String { "trails\(generation)" }

    /// The name of the public database's record that says what this
    /// generation's squares cover. The tool writes it for the installed builds
    /// that read the squares there.
    static var manifestRecordName: String { "\(namePrefix)\(DegreeGrid.nameSeparator)manifest" }

    /// The square's name, which ``SquareArchive/tile(named:)`` turns into the
    /// tile that holds it. A storage contract: installed builds ask the public
    /// database for it.
    static func recordName(for cell: TrailCell) -> String {
        DegreeGrid.name(prefix: namePrefix, cell.row, cell.column)
    }

    /// The square a name is for, or `nil` for a name that is not one of this
    /// generation's.
    static func cell(named name: String) -> TrailCell? {
        grid.square(named: name, prefix: namePrefix).map { TrailCell(row: $0.row, column: $0.column) }
    }
}

// MARK: - Measuring a route's box

nonisolated extension TrailCellBounds {
    /// How wide the box is in degrees of longitude, read the short way round.
    ///
    /// A route's box is a plain minimum and maximum, Overpass's `bb` included,
    /// so a route across the date line has `west` −179.99 and `east` 179.99. A
    /// width over 180° can only be that: no day hike spans half the planet.
    var longitudeSpanDegrees: Double {
        let raw = east - west
        return raw > Self.halfTurnDegrees ? raw - Self.fullTurnDegrees : raw
    }

    /// The box's diagonal on the ground, in meters. Great-circle along each
    /// edge: a degree of longitude is 111 km at the equator and 56 km at 60°N.
    var spanMeters: Double {
        let height = Self.distanceMeters(
            fromLatitude: south,
            longitude: west,
            toLatitude: north,
            longitude: west
        )
        let width = Self.distanceMeters(
            fromLatitude: south,
            longitude: west,
            toLatitude: south,
            longitude: west + longitudeSpanDegrees
        )
        return (height * height + width * width).squareRoot()
    }

    /// The middle of the box, which a route is filed under. Half a width east
    /// of `west` and not the average with `east`, which puts a route across the
    /// date line on the far side of the world. The longitude can come out below
    /// −180°, which the grid takes; `centerCoordinate` is the app's, in range.
    var center: (latitude: Double, longitude: Double) {
        (latitude: (south + north) / 2, longitude: west + longitudeSpanDegrees / 2)
    }

    private static let halfTurnDegrees: Double = 180
    private static let fullTurnDegrees: Double = 360
    /// The same radius `RouteGeometry` measures with.
    private static let earthRadiusMeters = 6_371_008.8

    /// `RouteGeometry.distanceMeters(from:to:)`, on plain numbers.
    private static func distanceMeters(
        fromLatitude startLatitude: Double,
        longitude startLongitude: Double,
        toLatitude endLatitude: Double,
        longitude endLongitude: Double
    ) -> Double {
        let radians = Double.pi / halfTurnDegrees
        var longitudeDelta = (endLongitude - startLongitude)
            .truncatingRemainder(dividingBy: fullTurnDegrees)
        if longitudeDelta > halfTurnDegrees { longitudeDelta -= fullTurnDegrees }
        if longitudeDelta < -halfTurnDegrees { longitudeDelta += fullTurnDegrees }
        let latitudeTerm = sin((endLatitude - startLatitude) * radians / 2)
        let longitudeTerm = sin(longitudeDelta * radians / 2)
        let haversine = latitudeTerm * latitudeTerm
            + cos(startLatitude * radians) * cos(endLatitude * radians) * longitudeTerm * longitudeTerm
        let bounded = min(max(haversine, 0), 1)
        return 2 * earthRadiusMeters * atan2(bounded.squareRoot(), (1 - bounded).squareRoot())
    }
}
