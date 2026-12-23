//
//  TrailGraphSquareGrid.swift
//  OpenHikes
//
//  The squares OpenStreetMap's trails are filed in for the trail graph, what
//  each one's record is called, and which square answers for a region. The
//  public database's records are at ``TrailGraphSquareGrid/squareZoom`` and
//  hold the trails alone, for builds v1.5-1 to v1.7-1. The tile server's
//  archive (``RoutingGraphArchive``) is at the regions' zoom, with the roads
//  too.
//
//  A square is a slippy-map tile, so that a region lies in exactly one. The
//  tool cannot compile ``SlippyTileMath``, so the arithmetic is spelled here
//  too, and `TrailGraphSquareGridTests` holds the two equal.
//
//  A way is filed under every square its box touches, whole, because Overpass
//  answers a region with every way that crosses it, from end to end.
//
//  Zoom 10 is 124,279 squares, the largest 6.0 MB, over Paris. Zoom 9 is a
//  third of the records, for four times a recording's download.
//
//  Compiled by the app and by `Scripts/trail-cells.sh`, so this file imports
//  Foundation and nothing of the app's, and says `nonisolated` on every
//  declaration.
//

import Foundation

/// One square of the trail graph's grid: a slippy-map tile at
/// ``TrailGraphSquareGrid/squareZoom``, or in ``RoutingGraphArchive`` at
/// ``TrailGraphSquareGrid/regionZoom``.
nonisolated struct TrailGraphSquare: Hashable, Sendable {
    var x: Int
    var y: Int
}

/// Where the trail graph's squares are, and what they are called.
nonisolated enum TrailGraphSquareGrid {
    /// The generation of ``TrailGraphSquareFile`` these records hold, and part
    /// of every record's name, for the reason ``TrailCellGrid/generation`` is.
    static let generation = 1

    /// The zoom of the slippy-map tiles a square is.
    static let squareZoom = 10

    /// The zoom of the provider's regions, which a square answers for.
    static let regionZoom = 12

    /// The latitude the slippy map stops at, `Mercator.latitudeLimit`'s
    /// figure.
    static let latitudeLimit = 85.0511287798066

    private static let halfTurnDegrees: Double = 180
    private static let fullTurnDegrees: Double = 360

    /// How many squares a side of the map is at `zoom`.
    static func tilesPerSide(atZoom zoom: Int = squareZoom) -> Int { 1 << zoom }
}

// MARK: - Which square

nonisolated extension TrailGraphSquareGrid {
    /// The square at `squareZoom` a region of the provider's grid lies in, or
    /// `nil` for one that is not a z12 tile. The app asks at
    /// ``RoutingGraphArchive/zoom``, where the square is the region itself.
    static func square(forRegionX x: Int, y: Int, zoom: Int, squareZoom: Int = squareZoom) -> TrailGraphSquare? {
        guard zoom == regionZoom, (0...regionZoom).contains(squareZoom) else { return nil }
        let shift = regionZoom - squareZoom
        let count = 1 << regionZoom
        guard (0..<count).contains(x), (0..<count).contains(y) else { return nil }
        return TrailGraphSquare(x: x >> shift, y: y >> shift)
    }

    /// Every square at `zoom` a way touches, each once: what the tool files it
    /// under.
    ///
    /// The squares of the box of its nodes, each step read the short way round
    /// (``turn(fromLongitude:to:)``), so the box of a way across the
    /// antimeridian runs on past ±180° and holds every square the way crosses.
    static func squares(
        touching nodes: [TrailGraphSquareFile.Node],
        coordinateScale: Int32,
        zoom: Int = squareZoom
    ) -> [TrailGraphSquare] {
        guard let first = nodes.first else { return [] }
        let scale = Double(coordinateScale)
        var south = Double(first.latitude) / scale
        var north = south
        var written = Double(first.longitude) / scale
        var west = written
        var east = written
        // Whole turns, so a longitude that is not moved is the one written.
        var turns = 0.0
        for node in nodes.dropFirst() {
            let latitude = Double(node.latitude) / scale
            let longitude = Double(node.longitude) / scale
            turns += turn(fromLongitude: written, to: longitude)
            written = longitude
            south = min(south, latitude)
            north = max(north, latitude)
            west = min(west, longitude + turns)
            east = max(east, longitude + turns)
        }
        return squares(touchingSouth: south, west: west, north: north, east: east, zoom: zoom)
    }

    /// Every square at `zoom` a box touches, each once.
    ///
    /// Its longitudes run west to east and may go on past ±180°: what lies
    /// past the line is the squares at the map's other edge. The line is the
    /// edge of the squares on both sides, so a box that reaches it touches
    /// both. Empty for a box that is not one.
    static func squares(
        touchingSouth south: Double,
        west: Double,
        north: Double,
        east: Double,
        zoom: Int = squareZoom
    ) -> [TrailGraphSquare] {
        guard south.isFinite, west.isFinite, north.isFinite, east.isFinite, south <= north, west <= east else {
            return []
        }
        let columns = Self.columns(west: west, east: east, zoom: zoom)
        // North is the smaller row: the slippy map counts down from the top.
        let rows = tileY(north, zoom: zoom)...tileY(south, zoom: zoom)
        return rows.flatMap { row in
            columns.map { TrailGraphSquare(x: $0, y: row) }
        }
    }

    /// The tile column a longitude falls in at `zoom`, inside the grid.
    static func tileX(_ longitude: Double, zoom: Int) -> Int {
        let count = 1 << zoom
        let column = Int(((longitude + halfTurnDegrees) / fullTurnDegrees * Double(count)).rounded(.down))
        return min(max(column, 0), count - 1)
    }

    /// The tile row a latitude falls in at `zoom`, inside the grid. In the
    /// form `Mercator.unitY(latitude:)` writes it, so that the two cannot
    /// round a point on an edge differently.
    static func tileY(_ latitude: Double, zoom: Int) -> Int {
        let count = 1 << zoom
        let clamped = min(max(latitude, -latitudeLimit), latitudeLimit)
        let sine = sin(clamped * .pi / halfTurnDegrees)
        let unit = 0.5 - log((1 + sine) / (1 - sine)) / (4 * .pi)
        return min(max(Int((unit * Double(count)).rounded(.down)), 0), count - 1)
    }

    /// The columns a box's longitudes reach, each once: its piece on each turn
    /// of the map it reaches, read as the map's own columns.
    private static func columns(west: Double, east: Double, zoom: Int) -> [Int] {
        guard east - west < fullTurnDegrees else { return Array(0..<tilesPerSide(atZoom: zoom)) }
        let firstTurn = Int(((west - halfTurnDegrees) / fullTurnDegrees).rounded(.up))
        let lastTurn = Int(((east + halfTurnDegrees) / fullTurnDegrees).rounded(.down))
        var columns: [Int] = []
        for turn in firstTurn...lastTurn {
            let shift = Double(turn) * fullTurnDegrees
            let piece = tileX(max(west - shift, -halfTurnDegrees), zoom: zoom)
                ... tileX(min(east - shift, halfTurnDegrees), zoom: zoom)
            columns += piece.filter { !columns.contains($0) }
        }
        return columns
    }
}

// MARK: - The short way round the antimeridian

nonisolated extension TrailGraphSquareGrid {
    /// The whole turn, in degrees, that `end` is moved by to stand the short
    /// way round from `start`, the longitude of the node before it on a way:
    /// 360° for a step written from 179.9° to −179.9°, −360° for one the other
    /// way, and none for a step of half a turn or less.
    ///
    /// OpenStreetMap writes a way across the date line as it is mapped, and
    /// read as plain numbers that step runs round the world through Greenwich.
    /// The tool files a way by this and ``TrailGraphSquareLibrary`` reads a
    /// region's ways by it, and the two have to agree: a trail its square
    /// lacks is a trail that is not there, with no reason to ask Overpass.
    static func turn(fromLongitude start: Double, to end: Double) -> Double {
        let step = end - start
        if step > halfTurnDegrees { return -fullTurnDegrees }
        if step < -halfTurnDegrees { return fullTurnDegrees }
        return 0
    }
}

// MARK: - What a square's record is called

nonisolated extension TrailGraphSquareGrid {
    private static var namePrefix: String { "graph\(generation)" }
    private static var zoomToken: String { "z\(squareZoom)" }

    /// The name of the record that says what this generation's squares cover.
    static var manifestRecordName: String { "\(namePrefix)\(DegreeGrid.nameSeparator)manifest" }

    /// The name `square`'s record is saved under and fetched by, a storage
    /// contract.
    static func recordName(for square: TrailGraphSquare) -> String {
        DegreeGrid.name(prefix: namePrefix, tokens: [zoomToken], square.x, square.y)
    }

    /// The square a record name is for, or `nil` for a name that is not one of
    /// this generation's squares.
    static func square(named name: String) -> TrailGraphSquare? {
        let numbers = DegreeGrid.numbers(
            named: name,
            prefix: namePrefix,
            tokens: [zoomToken],
            firstIn: 0..<tilesPerSide(),
            secondIn: 0..<tilesPerSide()
        )
        return numbers.map { TrailGraphSquare(x: $0.0, y: $0.1) }
    }
}
