//
//  PlaceSquareGrid.swift
//  OpenHikes
//
//  The squares OpenStreetMap's places are filed in ahead of time, what each is
//  called, and which of them a search has to read. Also compiled by
//  `Scripts/trail-cells.sh`: imports Foundation only.
//
//  **A square is a whole degree.** Measured on planet-261109: 3,512,623 places,
//  57.6 MB in 14,795 squares, the median 599 bytes, one in a hundred over 61
//  KB, and the largest, around Zürich, 229 KB. Quarter-degree squares would be
//  109,341, the largest 72 KB: a few kilobytes saved a search, for seven times
//  the fetches as a hiker moves. At a degree the widest search
//  (``TrailPointQuery/maximumRadiusMeters``) reads one to four squares, and
//  each one kept has 111 by 76 km of places at 47°N for *Add Place* where there
//  is no signal.
//
//  **A place is filed under every square its box touches**, and a node under
//  the one it stands in. So a search reads only the squares its own boxes
//  touch, and still finds a hut that reaches into them. ``TrailCellGrid`` files
//  a route once and reads further instead; that reach would have to be as wide
//  as the widest campsite here. On planet-261109, 413 places reach over an
//  edge, and none crosses the date line.
//

import Foundation

nonisolated struct PlaceSquare: Hashable, Sendable {
    /// Counted north from the south pole, so that no name carries a sign.
    var row: Int
    /// Counted east from the antimeridian.
    var column: Int
}

nonisolated enum PlaceSquareGrid {
    /// The generation of ``PlaceSquareFile`` the squares hold, and part of
    /// every square's name.
    static let generation = 1

    /// How many squares a degree is cut into, each way.
    static let squaresPerDegree = 1

    static let grid = DegreeGrid(squaresPerDegree: squaresPerDegree)

    static var rowCount: Int { grid.rowCount }
    static var columnCount: Int { grid.columnCount }
}

// MARK: - Which squares

nonisolated extension PlaceSquareGrid {
    /// Every square `box` touches, each once: the ones a search reads, and the
    /// ones a place is filed under.
    ///
    /// `box` is already split at the antimeridian
    /// (``CuratedTrailQuery/searchBoxes(for:)``) or is a place's, which is
    /// never split, so its `east` is never west of its `west`. Longitudes may
    /// have wrapped, and the north pole belongs to the last row. Empty for a
    /// box that is not one.
    static func squares(covering box: TrailCellBounds) -> [PlaceSquare] {
        grid.squares(south: box.south, west: box.west, north: box.north, east: box.east) { row, column in
            PlaceSquare(row: row, column: column)
        }
    }
}

// MARK: - What a square is called

nonisolated extension PlaceSquareGrid {
    private static var namePrefix: String { "places\(generation)" }

    /// The name of the public database's record that says what this
    /// generation's squares cover, for the installed builds that read them
    /// there.
    static var manifestRecordName: String { "\(namePrefix)\(DegreeGrid.nameSeparator)manifest" }

    /// The name `square` is filed under and asked for by: a storage contract
    /// with every installed build.
    static func recordName(for square: PlaceSquare) -> String {
        DegreeGrid.name(prefix: namePrefix, square.row, square.column)
    }

    /// The square `name` is for, or `nil` for a name that is not one of this
    /// generation's.
    static func square(named name: String) -> PlaceSquare? {
        grid.square(named: name, prefix: namePrefix).map { PlaceSquare(row: $0.row, column: $0.column) }
    }
}
