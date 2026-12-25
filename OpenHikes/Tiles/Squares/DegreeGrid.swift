//
//  DegreeGrid.swift
//  OpenHikes
//
//  The world filed by fractions of a degree: the arithmetic every set's grid
//  shares, and the writing and reading of a square's name. The names and the
//  edges are storage contracts (`AGENTS.md`, *Persistence and sync*), which
//  each grid's own tests pin.
//
//  Rows count north from the south pole and columns east from the antimeridian,
//  so that no name carries a sign. ``ElevationSquareGrid`` alone counts its
//  rows from the North Pole and shares only the counts. The north pole belongs
//  to the last row, and any longitude is taken, however many times it has
//  wrapped.
//
//  Compiled by `Scripts/trail-cells.sh` and `Scripts/offline-countries.sh` too:
//  nothing of the app's, `nonisolated` on every declaration.
//

nonisolated struct DegreeGrid: Equatable, Sendable {
    /// A square's side, in degrees, both ways. A power of two for every grid
    /// the app files, so dividing by it is exact.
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
    func row(ofLatitude latitude: Double) -> Int {
        let index = Int(((latitude + Self.quarterTurnDegrees) / sideDegrees).rounded(.down))
        return min(rowCount - 1, max(0, index))
    }

    func column(ofLongitude longitude: Double) -> Int {
        wrapped(unwrappedColumn(ofLongitude: longitude))
    }

    /// Counted on without wrapping, so a span across the antimeridian is still
    /// a run of consecutive numbers.
    func unwrappedColumn(ofLongitude longitude: Double) -> Int {
        Int(((longitude + Self.halfTurnDegrees) / sideDegrees).rounded(.down))
    }

    func wrapped(_ column: Int) -> Int {
        let remainder = column % columnCount
        return remainder < 0 ? remainder + columnCount : remainder
    }

    /// Every column between two longitudes, each once.
    func columns(from west: Double, through east: Double) -> [Int] {
        let first = unwrappedColumn(ofLongitude: west)
        let last = unwrappedColumn(ofLongitude: east)
        // All the way round, or further.
        guard last - first < columnCount else { return Array(0..<columnCount) }
        return (first...last).map(wrapped)
    }

    /// Every square a south/west/north/east box overlaps, each once, made by
    /// `square` from its row and column. The longitudes run west to east and
    /// may go on past ±180°. Empty for a box that is not one.
    func squares<Square>(
        covering box: GridBox,
        _ square: (_ row: Int, _ column: Int) -> Square
    ) -> [Square] {
        guard box.isFiniteAndOrdered else { return [] }
        let rows = row(ofLatitude: box.south)...row(ofLatitude: box.north)
        let columns = columns(from: box.west, through: box.east)
        return rows.flatMap { row in
            columns.map { square(row, $0) }
        }
    }

    func southWest(row: Int, column: Int) -> (latitude: Double, longitude: Double) {
        (
            latitude: Double(row) * sideDegrees - Self.quarterTurnDegrees,
            longitude: Double(column) * sideDegrees - Self.halfTurnDegrees
        )
    }
}

// MARK: - What a square is called

nonisolated extension DegreeGrid {
    static let nameSeparator: Character = "_"

    /// The shape of every square's name: `<prefix>_<tokens…>_<first>_<second>`,
    /// the last two its row and column, or its x and y.
    static func name(prefix: String, tokens: [String], _ first: Int, _ second: Int) -> String {
        ([prefix] + tokens + [String(first), String(second)]).joined(separator: String(nameSeparator))
    }

    static func name(prefix: String, _ first: Int, _ second: Int) -> String {
        name(prefix: prefix, tokens: [], first, second)
    }

    /// The two numbers a name of that shape ends in, or `nil` for a name with
    /// another prefix, other tokens, more or fewer parts, or a number outside
    /// its range.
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
    /// not one of its squares'.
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

// MARK: - A box

/// A south/west/north/east box, in degrees or in a square's own units.
nonisolated struct GridBox: Hashable, Sendable {
    var south: Double
    var west: Double
    var north: Double
    var east: Double

    var isFiniteAndOrdered: Bool {
        south.isFinite && west.isFinite && north.isFinite && east.isFinite && south <= north && west <= east
    }

    /// Whether any of the step that runs `step.x` east and `step.y` north from
    /// `start` is inside the box, by Liang–Barsky. A step that runs along an
    /// edge, or that only touches a corner, counts.
    func touches(from start: (x: Double, y: Double), step: (x: Double, y: Double)) -> Bool {
        let sides = [
            (direction: -step.x, room: start.x - west),
            (direction: step.x, room: east - start.x),
            (direction: -step.y, room: start.y - south),
            (direction: step.y, room: north - start.y),
        ]
        var entering = 0.0
        var leaving = 1.0
        for side in sides {
            if side.direction == 0 {
                // Running along this side: inside it all the way, or outside
                // it.
                guard side.room >= 0 else { return false }
                continue
            }
            let crossing = side.room / side.direction
            if side.direction < 0 {
                entering = max(entering, crossing)
            } else {
                leaving = min(leaving, crossing)
            }
            guard entering <= leaving else { return false }
        }
        return true
    }
}
