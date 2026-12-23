//
//  RouteSquareGrid.swift
//  OpenHikes
//
//  The squares the hiking-routes layer is filed in. `Scripts/trail-cells.sh
//  build-routes` files each way of a `route=hiking` relation **once** a square
//  (``RouteSquareFile``), at four levels, each simplified to what its zooms can
//  show and holding only the networks they draw. Measured on the planet of
//  2026-11-09:
//
//  | Level      | Zooms  | Square | Simplified | Units  | Routes          | Whole set | Largest |
//  |------------|--------|--------|------------|--------|-----------------|-----------|---------|
//  | `overview` | 7–9    | 4°     | 300 m      | 1e-4°  | iwn and nwn     | 11 MB     | 1.2 MB  |
//  | `region`   | 10–11  | 1°     | 40 m       | 1e-5°  | rwn and up      | 30 MB     | 589 KB  |
//  | `area`     | 12–13  | 0.5°   | 8 m        | 1e-5°  | all             | 74 MB     | 335 KB  |
//  | `detail`   | 14 on  | 0.25°  | none       | 1e-6°  | all             | 228 MB    | 379 KB  |
//
//  A side keeps the busiest square small: 4° at zooms 10 and 11 was 6 MB.
//
//  **A segment is filed in every square its box touches**, so a map tile needs
//  only the squares it overlaps to draw every line through it.
//
//  Compiled by `Scripts/trail-cells.sh` and `Scripts/offline-countries.sh` too:
//  Foundation only, `nonisolated` on every declaration.
//

import Foundation

/// The kind of network a route is waymarked as, OpenStreetMap's `network` tag,
/// from least to most important. A line is coloured by the most important of
/// the routes that share it.
nonisolated enum RouteNetwork: UInt8, Comparable, Sendable {
    case international = 4
    case local = 1
    case national = 3
    case other = 0
    case regional = 2

    /// The order lines are stroked in.
    static let leastImportantFirst: [Self] = [.other, .local, .regional, .national, .international]

    init(tag: String?) {
        switch tag {
        case "iwn": self = .international
        case "nwn": self = .national
        case "rwn": self = .regional
        case "lwn": self = .local
        default: self = .other
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

nonisolated enum RouteSquareLevel: Int, Sendable {
    case area = 2
    case detail = 3
    case overview = 0
    case region = 1

    static let shallowestFirst: [Self] = [.overview, .region, .area, .detail]

    /// The shallowest zoom the layer draws at all. Shallower, nobody could
    /// follow a marked route from it.
    static let minimumZoom = 7

    /// `nil` for a zoom shallower than ``minimumZoom``.
    static func level(forZoom zoom: Int) -> Self? {
        guard zoom >= minimumZoom else { return nil }
        return shallowestFirst.last { $0.firstZoom <= zoom }
    }

    var firstZoom: Int {
        switch self {
        case .overview: Self.minimumZoom
        case .region: Self.regionZoom
        case .area: Self.areaZoom
        case .detail: Self.detailZoom
        }
    }

    /// In degrees, both ways.
    var squareDegrees: Double {
        switch self {
        case .overview: Self.overviewSquareDegrees
        case .region: 1
        case .area: 0.5
        case .detail: 0.25
        }
    }

    // periphery:ignore - read by the tool behind `Scripts/trail-cells.sh`,
    // which compiles this file, when it simplifies a level's lines.
    /// How far a simplified line may stray from the way, in meters: under a
    /// pixel at the level's deepest zoom. `0` keeps every point.
    var toleranceMeters: Double {
        switch self {
        case .overview: Self.overviewToleranceMeters
        case .region: Self.regionToleranceMeters
        case .area: Self.areaToleranceMeters
        case .detail: 0
        }
    }

    // periphery:ignore - read by the tool behind `Scripts/trail-cells.sh`,
    // which compiles this file, when it writes a level's squares.
    /// How many coordinate units make a degree in this level's files.
    var coordinateScale: Int32 {
        switch self {
        case .overview: Self.overviewScale
        case .region, .area: Self.areaScale
        case .detail: Self.detailScale
        }
    }

    /// The least important network filed at this level: the layer draws no
    /// lesser one at its zooms (``HikingRoutesStyle``).
    var minimumNetwork: RouteNetwork {
        switch self {
        case .overview: .national
        case .region: .regional
        case .area, .detail: .other
        }
    }

    var nameToken: String { "z\(firstZoom)" }

    private static let regionZoom = 10
    private static let areaZoom = 12
    private static let detailZoom = 14
    private static let overviewSquareDegrees: Double = 4
    private static let overviewToleranceMeters: Double = 300
    private static let regionToleranceMeters: Double = 40
    private static let areaToleranceMeters: Double = 8
    private static let overviewScale: Int32 = 10_000
    private static let areaScale: Int32 = 100_000
    private static let detailScale: Int32 = 1_000_000
}

nonisolated struct RouteSquare: Hashable, Sendable {
    var level: RouteSquareLevel
    /// Counted north from the south pole, so no square's name carries a sign.
    var row: Int
    var column: Int
}

nonisolated struct RouteSquareBounds: Equatable, Sendable {
    var south: Double
    var west: Double
    var north: Double
    var east: Double
}

nonisolated enum RouteSquareGrid {
    /// The generation of ``RouteSquareFile`` these squares hold, and part of
    /// every square's name, for the reason ``TrailCellGrid/generation`` is.
    static let generation = 1

    static func grid(of level: RouteSquareLevel) -> DegreeGrid {
        DegreeGrid(sideDegrees: level.squareDegrees)
    }

    static func rowCount(of level: RouteSquareLevel) -> Int {
        grid(of: level).rowCount
    }

    static func columnCount(of level: RouteSquareLevel) -> Int {
        grid(of: level).columnCount
    }
}

// MARK: - Which square

nonisolated extension RouteSquareGrid {
    /// The square of `level` that holds a point.
    static func square(at level: RouteSquareLevel, latitude: Double, longitude: Double) -> RouteSquare {
        let grid = grid(of: level)
        return RouteSquare(
            level: level,
            row: grid.row(ofLatitude: latitude),
            column: grid.column(ofLongitude: longitude)
        )
    }

    /// Every square of `level` that overlaps `box`, whose longitudes run west
    /// to east and may go on past ±180°. Empty for a box that is not one.
    static func squares(at level: RouteSquareLevel, covering box: RouteSquareBounds) -> [RouteSquare] {
        grid(of: level).squares(south: box.south, west: box.west, north: box.north, east: box.east) { row, column in
            RouteSquare(level: level, row: row, column: column)
        }
    }

    static func bounds(of square: RouteSquare) -> RouteSquareBounds {
        let side = square.level.squareDegrees
        let corner = grid(of: square.level).southWest(row: square.row, column: square.column)
        return RouteSquareBounds(
            south: corner.latitude,
            west: corner.longitude,
            north: corner.latitude + side,
            east: corner.longitude + side
        )
    }
}

// MARK: - What a square is called

nonisolated extension RouteSquareGrid {
    private static var namePrefix: String { "routes\(generation)" }

    /// The public database's record that says what this generation's squares
    /// cover, as ``TrailCellGrid/manifestRecordName`` does for the day hikes'.
    static var manifestRecordName: String { "\(namePrefix)\(DegreeGrid.nameSeparator)manifest" }

    /// A storage contract, like every square's name.
    static func recordName(for square: RouteSquare) -> String {
        DegreeGrid.name(prefix: namePrefix, tokens: [square.level.nameToken], square.row, square.column)
    }

    /// The square a name is for, or `nil` for a name that is not one of this
    /// generation's squares.
    static func square(named name: String) -> RouteSquare? {
        RouteSquareLevel.shallowestFirst.lazy.compactMap { level in
            grid(of: level).square(named: name, prefix: namePrefix, tokens: [level.nameToken])
                .map { RouteSquare(level: level, row: $0.row, column: $0.column) }
        }.first
    }
}
