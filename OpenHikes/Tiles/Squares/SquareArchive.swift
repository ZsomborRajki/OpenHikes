//
//  SquareArchive.swift
//  OpenHikes
//
//  The pre-built squares on the OpenHikes tile server: the five sets, what an
//  archive of each is called, which tile of it a square is, and where that tile
//  is asked for. `Scripts/trail-cells.sh` builds each set as one PMTiles
//  archive, which ``SquareArchiveServer`` reads a tile at a time.
//
//  **A tile is a square.** The trail graph's tiles are the slippy-map tiles of
//  its regions. The other four sets are squares of latitude and longitude,
//  which no slippy-map tile lines up with, so a square goes in at its own row
//  and column, at the shallowest zoom whose grid has room for every square of
//  its kind, and the hiking-routes layer's four levels take four zooms. Such an
//  archive is a store of files by name, not a map. The zooms are a storage
//  contract (`SquareArchiveTests`).
//
//  Compiled by `Scripts/trail-cells.sh` and `Scripts/offline-countries.sh` too,
//  so app and tools cannot disagree about where a square is: Foundation and the
//  grids only, `nonisolated` on every declaration.
//

import Foundation

nonisolated struct SquareArchiveTile: Hashable, Sendable {
    var zoom: Int
    var x: Int
    var y: Int
}

nonisolated enum SquareArchive: String, CaseIterable, Sendable {
    /// The heights a line with none is given (``ElevationSquareGrid``).
    case elevation = "elevation"
    /// What a place search offers (``PlaceSquareGrid``).
    case places = "places"
    /// The hiking-routes layer (``RouteSquareGrid``), four levels of it.
    case routes = "routes"
    /// The trail graph: a tile is one of its regions (``RoutingGraphArchive``).
    case routing = "routing"
    /// The Community tab's day hikes (``TrailCellGrid``).
    case trails = "trails"

    /// The list the tile server's manifest names this set's archives under, and
    /// what each archive's name begins with: `trails-20261122-00`.
    var listName: String { rawValue }

    /// The generation of the files its tiles hold, which every square's name
    /// carries too. This build passes over an archive of another.
    var generation: Int {
        switch self {
        case .routing: RoutingGraphArchive.generation
        case .trails: TrailCellGrid.generation
        case .routes: RouteSquareGrid.generation
        case .places: PlaceSquareGrid.generation
        case .elevation: ElevationSquareGrid.generation
        }
    }

    var zooms: ClosedRange<Int> {
        switch self {
        case .routing:
            RoutingGraphArchive.zoom...RoutingGraphArchive.zoom
        case .trails:
            Self.trailsZoom...Self.trailsZoom
        case .routes:
            Self.routesZoom(of: .overview)...Self.routesZoom(of: .detail)
        case .places:
            Self.placesZoom...Self.placesZoom
        case .elevation:
            Self.elevationZoom...Self.elevationZoom
        }
    }

    /// The deepest of them, which the manifest lists an archive with.
    var zoom: Int { zooms.upperBound }

    /// Whether `name` is one of this set's archives: the set's list name, then
    /// hyphenated parts of lower-case letters and digits. Nothing else, so a
    /// name off the network names an archive on that server and no other path.
    func isArchiveName(_ name: String) -> Bool {
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        return (1...Self.maximumNameLength).contains(name.count)
            && parts.first == Substring(listName)
            && parts.allSatisfy { part in
                !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) }
            }
    }

    /// What the tile server's TileJSON gives an archive of tiles of no type it
    /// knows.
    static let tileExtension = "bin"

    /// `<archive>/<z>/<x>/<y>.bin`, under the server's root.
    static func path(of tile: SquareArchiveTile, inArchive archive: String) -> String {
        "\(archive)/\(tile.zoom)/\(tile.x)/\(tile.y).\(tileExtension)"
    }

    private static let maximumNameLength = 64
}

// MARK: - Which tile a square is

nonisolated extension SquareArchive {
    /// The tile that holds the square named `name`, or `nil` for a name that is
    /// not one of this generation's squares.
    func tile(named name: String) -> SquareArchiveTile? {
        switch self {
        case .routing:
            return RoutingGraphArchive.tile(named: name).map { tile in
                SquareArchiveTile(zoom: RoutingGraphArchive.zoom, x: tile.x, y: tile.y)
            }

        case .trails:
            return TrailCellGrid.cell(named: name).map { cell in
                SquareArchiveTile(zoom: Self.trailsZoom, x: cell.column, y: cell.row)
            }

        case .routes:
            return RouteSquareGrid.square(named: name).map { square in
                SquareArchiveTile(zoom: Self.routesZoom(of: square.level), x: square.column, y: square.row)
            }

        case .places:
            return PlaceSquareGrid.square(named: name).map { square in
                SquareArchiveTile(zoom: Self.placesZoom, x: square.column, y: square.row)
            }

        case .elevation:
            return ElevationSquareGrid.square(named: name).map { square in
                SquareArchiveTile(zoom: Self.elevationZoom, x: square.column, y: square.row)
            }
        }
    }

    /// The name of the square a tile holds, or `nil` for a tile that is no
    /// square: what the tool reads an archive back by.
    func name(of tile: SquareArchiveTile) -> String? {
        let name: String? = switch self {
        case .routing:
            tile.zoom == RoutingGraphArchive.zoom
                ? RoutingGraphArchive.squareName(for: TrailGraphSquare(x: tile.x, y: tile.y))
                : nil

        case .trails:
            tile.zoom == Self.trailsZoom
                ? TrailCellGrid.recordName(for: TrailCell(row: tile.y, column: tile.x))
                : nil

        case .routes:
            RouteSquareLevel.shallowestFirst.first(where: { Self.routesZoom(of: $0) == tile.zoom }).map { level in
                RouteSquareGrid.recordName(for: RouteSquare(level: level, row: tile.y, column: tile.x))
            }

        case .places:
            tile.zoom == Self.placesZoom
                ? PlaceSquareGrid.recordName(for: PlaceSquare(row: tile.y, column: tile.x))
                : nil

        case .elevation:
            tile.zoom == Self.elevationZoom
                ? ElevationSquareGrid.recordName(for: ElevationSquare(row: tile.y, column: tile.x))
                : nil
        }
        // One past the grid's last row or column names no square.
        guard let name, self.tile(named: name) == tile else { return nil }
        return name
    }

    /// 1,440 squares round.
    private static var trailsZoom: Int {
        zoom(holdingRows: TrailCellGrid.rowCount, columns: TrailCellGrid.columnCount)
    }

    /// 360 squares round.
    private static var placesZoom: Int {
        zoom(holdingRows: PlaceSquareGrid.rowCount, columns: PlaceSquareGrid.columnCount)
    }

    /// 2,880 squares round. A degree is the 8 × 8 tiles under one tile of zoom
    /// 9, so its squares are one run of tile ids.
    static var elevationZoom: Int {
        zoom(holdingRows: ElevationSquareGrid.rowCount, columns: ElevationSquareGrid.columnCount)
    }

    /// 7 for the 4° overview, then 9, 10 and 11: one zoom a level.
    private static func routesZoom(of level: RouteSquareLevel) -> Int {
        zoom(holdingRows: RouteSquareGrid.rowCount(of: level), columns: RouteSquareGrid.columnCount(of: level))
    }

    /// The shallowest zoom whose grid, `2^z` tiles each way, has room for every
    /// row and column.
    private static func zoom(holdingRows rows: Int, columns: Int) -> Int {
        var zoom = 0
        while 1 << zoom < max(rows, columns) {
            zoom += 1
        }
        return zoom
    }
}
