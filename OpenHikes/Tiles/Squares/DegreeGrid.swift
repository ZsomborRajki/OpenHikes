//
//  DegreeGrid.swift
//  OpenHikes
//
//  The world filed by fractions of a degree: the arithmetic the day hikes'
//  squares (``TrailCellGrid``), the hiking-routes layer's four levels
//  (``RouteSquareGrid``) and the places' squares (``PlaceSquareGrid``) share;
//  the counts the heights' squares (``ElevationSquareGrid``) share, whose rows
//  run from the North Pole after their posts; and the writing and reading of
//  a record name that those and the trail graph's (``TrailGraphSquareGrid``)
//  share.
//
//  Each set used to write its own row, column and wrap, and its own split
//  and range check for a name. The names and the edges are storage contracts
//  (`AGENTS.md`, *Persistence and sync*), so a fix to one copy, at the north
//  pole's row or at a longitude wrapped several times, had to be repeated in
//  each. Every grid's own tests still pin its names and edges.
//
//  Here rows count north from the south pole and columns east from the
//  antimeridian, so that no record name carries a sign. The north pole
//  belongs to the last row rather than to one past it, and any longitude is
//  taken, however many times it has wrapped.
//
//  `Scripts/trail-cells.sh` and `Scripts/offline-countries.sh` compile every
//  grid, and this file with them, so it imports nothing of the app's.
//

nonisolated struct DegreeGrid: Equatable, Sendable {
    /// A square's side, in degrees, both ways.
    ///
    /// A latitude's place is worked out by dividing by this, which for every
    /// grid the app files is a power of two, so the division is exact and
    /// reads the same as multiplying by the squares in a degree.
    let sideDegrees: Double

    init(sideDegrees: Double) {
        self.sideDegrees = sideDegrees
    }

    init(squaresPerDegree: Int) {
        self.init(sideDegrees: 1 / Double(squaresPerDegree))
    }

    var rowCount: Int { Int((Self.halfTurnDegrees / sideDegrees).rounded()) }
    var columnCount: Int { Int((Self.fullTurnDegrees / sideDegrees).rounded()) }

    private static let quarterTurnDegrees: Double = 90
    private static let halfTurnDegrees: Double = 180
    private static let fullTurnDegrees: Double = 360
}

// MARK: - Which square

nonisolated extension DegreeGrid {
    /// The row a latitude falls in, the poles' included.
    func row(ofLatitude latitude: Double) -> Int {
        let index = Int(((latitude + Self.quarterTurnDegrees) / sideDegrees).rounded(.down))
        return min(rowCount - 1, max(0, index))
    }

    /// The column a longitude falls in, wrapped into the grid.
    func column(ofLongitude longitude: Double) -> Int {
        wrapped(unwrappedColumn(ofLongitude: longitude))
    }

    /// The column a longitude falls in, counted on without wrapping, so a
    /// span across the antimeridian is still a run of consecutive numbers.
    func unwrappedColumn(ofLongitude longitude: Double) -> Int {
        Int(((longitude + Self.halfTurnDegrees) / sideDegrees).rounded(.down))
    }

    /// A column counted on past either end of the grid, brought back into it.
    func wrapped(_ column: Int) -> Int {
        let remainder = column % columnCount
        return remainder < 0 ? remainder + columnCount : remainder
    }

    /// Every column between two longitudes, each once, wrapped into the grid.
    func columns(from west: Double, through east: Double) -> [Int] {
        let first = unwrappedColumn(ofLongitude: west)
        let last = unwrappedColumn(ofLongitude: east)
        // All the way round, or further: every column, and each only once.
        guard last - first < columnCount else { return Array(0..<columnCount) }
        return (first...last).map(wrapped)
    }

    /// Every square a south/west/north/east box overlaps, each once, made by
    /// `square` from its row and column.
    ///
    /// The box's longitudes run west to east and may go on past ±180°: its
    /// columns wrap round to the squares across the antimeridian. Empty for a
    /// box that is not one.
    func squares<Square>(
        south: Double,
        west: Double,
        north: Double,
        east: Double,
        _ square: (_ row: Int, _ column: Int) -> Square
    ) -> [Square] {
        guard south.isFinite, west.isFinite, north.isFinite, east.isFinite,
              south <= north, west <= east
        else { return [] }
        let rows = row(ofLatitude: south)...row(ofLatitude: north)
        let columns = columns(from: west, through: east)
        return rows.flatMap { row in
            columns.map { square(row, $0) }
        }
    }

    /// The south-west corner of the square at `row` and `column`.
    func southWest(row: Int, column: Int) -> (latitude: Double, longitude: Double) {
        (
            latitude: Double(row) * sideDegrees - Self.quarterTurnDegrees,
            longitude: Double(column) * sideDegrees - Self.halfTurnDegrees
        )
    }
}

// MARK: - What a square is called

nonisolated extension DegreeGrid {
    /// The separator between the parts of every square's name.
    static let nameSeparator: Character = "_"

    /// `<prefix>_<tokens…>_<first>_<second>`: the shape of every square's
    /// name, whose last two parts are its row and column, or its x and y.
    static func name(prefix: String, tokens: [String], _ first: Int, _ second: Int) -> String {
        ([prefix] + tokens + [String(first), String(second)]).joined(separator: String(nameSeparator))
    }

    /// `<prefix>_<first>_<second>`, a name with no tokens between.
    static func name(prefix: String, _ first: Int, _ second: Int) -> String {
        name(prefix: prefix, tokens: [], first, second)
    }

    /// The two numbers a name of that shape ends in, or `nil` for a name that
    /// has another prefix or other tokens, more or fewer parts, or a number
    /// outside its range.
    static func numbers(
        named name: String,
        prefix: String,
        tokens: [String],
        firstIn firstRange: Range<Int>,
        secondIn secondRange: Range<Int>
    ) -> (Int, Int)? {
        let parts = name.split(separator: nameSeparator, omittingEmptySubsequences: false)
        guard parts.count == tokens.count + 3, parts[0] == prefix,
              zip(parts.dropFirst(), tokens).allSatisfy({ $0 == $1 }),
              let first = Int(parts[parts.count - 2]), let second = Int(parts[parts.count - 1]),
              firstRange.contains(first), secondRange.contains(second)
        else { return nil }
        return (first, second)
    }

    /// This grid's row and column a name ends in, or `nil` for a name that is
    /// not one of its squares' — see ``numbers(named:prefix:tokens:firstIn:secondIn:)``.
    func square(named name: String, prefix: String, tokens: [String] = []) -> (row: Int, column: Int)? {
        let numbers = Self.numbers(
            named: name,
            prefix: prefix,
            tokens: tokens,
            firstIn: 0..<rowCount,
            secondIn: 0..<columnCount
        )
        return numbers.map { (row: $0.0, column: $0.1) }
    }
}
