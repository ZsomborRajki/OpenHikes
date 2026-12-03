//
//  ReliefContours.swift
//  OpenHikes
//
//  The lines along which a tile's ground is at one height, traced through
//  the same heights its relief is shaded from (``ReliefHeights``): every
//  so many metres a line, and every few lines a heavier one; every so many
//  feet for a reader who reads a summit's height in feet (``Unit``), so
//  the heights written along the lines are round numbers of the reader's
//  own unit, as on a map surveyed in feet.
//
//  Traced a cell of four samples at a time (marching squares): a line
//  crosses the side of a cell between a sample above its height and one
//  below, as far along as the height is between the two. The samples are
//  the zoom's own grid, which the tile beside this one shares, so a line
//  leaves one tile where it enters the next. And the samples are a smoothed
//  surface, so a line is a curve rather than the staircase the posts would
//  trace.
//
//  The crossings are joined into runs, each a line's whole course through
//  the tile, so a run can be measured: one that closes on itself round a
//  few samples is noise in level ground, and is left out
//  (``shortestLoop``).
//
//  A run keeps the height it was traced at, which is what a map writes
//  along the line (`VectorTileContourFigures`): the figure is the line's
//  own, never read back off the ground. And every run is handed over the
//  same way round and in the same order whenever the same ground is
//  traced, the higher ground on its left, so whatever is placed along the
//  runs is placed alike at every drawing.
//

import Algorithms
import CoreGraphics
import Foundation
import OpenHikesShared

nonisolated enum ReliefContours {
    /// What the lines are spaced in, and their heights written in.
    enum Unit: Sendable, Hashable {
        case feet
        case meters

        /// The reader's: feet wherever a summit's height on the map is in
        /// feet (`HikeFormat.elevation`), which is wherever the roads are
        /// signed in miles.
        static func reading(in locale: Locale = .autoupdatingCurrent) -> Self {
            WidgetFormat.prefersImperialRoadUnits(in: locale) ? .feet : .meters
        }

        /// How many metres one of it is.
        var meters: Double {
            switch self {
            case .feet: UnitLength.feet.converter.baseUnitValue(fromValue: 1)
            case .meters: 1
            }
        }
    }

    // swiftlint:disable no_magic_numbers
    /// How a map's contour lines look. Every figure is named by the zoom or
    /// the property it is the value of.
    struct Look: Sendable {
        var plain: VectorTileStyle.Line
        var index: VectorTileStyle.Line

        /// How far apart in height the lines are at `zoom`, in metres, and
        /// every how many of them one is heavier; `nil` where none are
        /// drawn. In feet, the steps a map surveyed in feet takes, each
        /// near the metres' and every fifth line a round hundred or
        /// thousand feet.
        func interval(atZoom zoom: Int, in unit: Unit = .meters) -> (every: Double, index: Int)? {
            let interval: (every: Double, index: Int)? = switch (unit, zoom) {
            case (_, ..<12): nil
            case (.meters, 12): (100, 5)
            case (.meters, 13): (50, 4)
            case (.meters, 14): (20, 5)
            case (.meters, _): (10, 5)
            case (.feet, 12): (400, 5)
            case (.feet, 13): (200, 5)
            case (.feet, 14): (80, 5)
            case (.feet, _): (40, 5)
            }
            return interval.map { ($0.every * unit.meters, $0.index) }
        }

        /// The light map's: a brown that reads over a wood and a meadow and
        /// is lost under neither's shadow.
        static let light = Self(
            plain: VectorTileStyle.Line(
                color: VectorTileStyle.color("#8C6A4A"),
                width: ZoomCurve([(12, 0.35), (14, 0.4), (17, 0.6)]),
                alpha: 0.32
            ),
            index: VectorTileStyle.Line(
                color: VectorTileStyle.color("#8C6A4A"),
                width: ZoomCurve([(12, 0.55), (14, 0.7), (17, 1.0)]),
                alpha: 0.46
            )
        )

        /// The dark map's: the same lines, fainter. The brown is the
        /// style's, and the dark map's palette gives a pale one for it
        /// (`VectorTileDarkPalette.swift`); a pale line on dark ground
        /// stands further out than a dark one on pale ground, so each is
        /// laid thinner to weigh what the light map's does.
        static let dark: Self = {
            var look = light
            look.plain.alpha = 0.24
            look.index.alpha = 0.4
            return look
        }()
    }
    // swiftlint:enable no_magic_numbers

    /// The fewest of the cells' sides a line that closes on itself crosses:
    /// a ring round fewer is two or three samples across.
    static let shortestLoop = 10

    /// How many cells beyond each of the tile's edges are traced. A ring
    /// short enough to be left out is narrower than this, so one that
    /// reaches into the tile is traced whole, and left out of this tile as
    /// it is out of the one beside it, rather than drawn as the stub its
    /// near half would be.
    static let overlap = shortestLoop / 2

    /// One line's course through a tile's cells.
    struct Run: Equatable, Sendable {
        /// The height the line is at, in metres.
        let height: Double
        /// Whether it is one of the heavier lines.
        let isIndex: Bool
        /// Where it runs, in samples as the paths are, with the higher
        /// ground on its left as it goes on a picture whose rows run down.
        let points: [CGPoint]
        /// Whether it comes back to its first point, which is then not
        /// repeated as its last.
        let isClosed: Bool
    }

    /// A tile's lines: the two paths they are stroked from, and each line
    /// by itself.
    struct Lines {
        let plain: CGPath
        let index: CGPath
        /// Every line the paths hold, the lowest first, and of those of
        /// one height the open ones and then the closed ones, each from
        /// the north-west.
        let runs: [Run]
    }

    /// The lines of `heights`, in samples: a sample's own place is its
    /// column and row, the first of the margin's being 0. Lines every
    /// `every` metres, each `indexEvery`-th of them in `index` and the rest
    /// in `plain`.
    static func lines(
        of heights: ReliefHeights,
        every: Double,
        indexEvery: Int
    ) -> Lines {
        let plain = CGMutablePath()
        let index = CGMutablePath()
        var crossings: [Int: Crossings] = [:]
        let width = heights.width
        // The cells the tile's ground is in, half of the first and of the
        // last, and those beyond them.
        let cells = max(heights.margin - 1 - overlap, 0)..<min(heights.margin + heights.side + overlap, width - 1)
        let step = Float(every)
        heights.heights.withUnsafeBufferPointer { samples in
            for row in cells {
                for column in cells {
                    let cell = Cell(
                        column: column,
                        row: row,
                        northWest: samples[row * width + column],
                        northEast: samples[row * width + column + 1],
                        southEast: samples[(row + 1) * width + column + 1],
                        southWest: samples[(row + 1) * width + column]
                    )
                    guard let levels = cell.levels(every: step) else { continue }
                    for level in levels {
                        cell.cross(Float(level) * step, into: &crossings[level, default: Crossings()])
                    }
                }
            }
        }
        var runs: [Run] = []
        // A dictionary hands its keys over in an order of its own at each
        // launch.
        for level in crossings.keys.sorted() {
            let isIndex = level.isMultiple(of: indexEvery)
            for run in crossings[level]?.runs() ?? [] {
                let points = run.places.map(\.point)
                let path = isIndex ? index : plain
                path.addLines(between: points)
                if run.isClosed { path.closeSubpath() }
                runs.append(Run(
                    height: Double(level) * every,
                    isIndex: isIndex,
                    points: points,
                    isClosed: run.isClosed
                ))
            }
        }
        return Lines(plain: plain, index: index, runs: runs)
    }
}

// MARK: - A cell

nonisolated private extension ReliefContours {
    /// Four samples, and the square of ground between them.
    struct Cell {
        let column: Int
        let row: Int
        let northWest: Float
        let northEast: Float
        let southEast: Float
        let southWest: Float

        /// The lines that cross it, by how many steps above the sea each
        /// is; `nil` where none does, or a corner has no height.
        func levels(every step: Float) -> ClosedRange<Int>? {
            let lowest = min(min(northWest, northEast), min(southEast, southWest))
            let highest = max(max(northWest, northEast), max(southEast, southWest))
            guard !(northWest + northEast + southEast + southWest).isNaN else { return nil }
            // A line is where the ground reaches a height: a corner exactly
            // at one is above it.
            let first = Int((lowest / step).rounded(.down)) + 1
            let last = Int((highest / step).rounded(.down))
            return first <= last ? first...last : nil
        }

        /// The line at `height` through this cell, added to `crossings`:
        /// one stretch, or two where the cell is a saddle.
        func cross(_ height: Float, into crossings: inout Crossings) {
            var sides: [Side] = []
            let corners = [northWest, northEast, southEast, southWest].map { $0 >= height }
            for (side, ends) in zip(Side.allCases, Side.corners) where corners[ends.0] != corners[ends.1] {
                sides.append(side)
            }
            switch sides.count {
            case 2:
                crossings.join(point(on: sides[0], at: height), point(on: sides[1], at: height))
            case 4:
                // A saddle: two corners above across from each other. The
                // middle's height says which pair the lines go round.
                let middle = (northWest + northEast + southEast + southWest) / 4
                let roundNorthWest = (middle >= height) != corners[0]
                let pairs: [(Side, Side)] = roundNorthWest
                    ? [(.north, .west), (.east, .south)]
                    : [(.north, .east), (.south, .west)]
                for (from, to) in pairs {
                    crossings.join(point(on: from, at: height), point(on: to, at: height))
                }
            default:
                break
            }
        }

        /// Where the line at `height` crosses `side`, as a place on the
        /// grid of the cells' sides: see ``Crossings/Place``.
        private func point(on side: Side, at height: Float) -> Crossings.Place {
            switch side {
            case .north: place(column, row, isAcross: true, from: northWest, to: northEast, at: height)
            case .south: place(column, row + 1, isAcross: true, from: southWest, to: southEast, at: height)
            case .west: place(column, row, isAcross: false, from: northWest, to: southWest, at: height)
            case .east: place(column + 1, row, isAcross: false, from: northEast, to: southEast, at: height)
            }
        }

        /// The crossing of the side that begins at `sideColumn` and
        /// `sideRow`, between the samples `from` at its western or northern
        /// end and `to` at its other.
        private func place(
            _ sideColumn: Int,
            _ sideRow: Int,
            isAcross: Bool,
            from: Float,
            to: Float,
            at height: Float
        ) -> Crossings.Place {
            Crossings.Place(
                sideColumn,
                sideRow,
                isAcross: isAcross,
                along: Self.share(from, to, height),
                risesToStart: from >= height
            )
        }

        /// How far from `from` to `to` the ground is at `height`.
        private static func share(_ from: Float, _ to: Float, _ height: Float) -> Float {
            min(max((height - from) / (to - from), 0), 1)
        }
    }

    enum Side: CaseIterable {
        case north
        case east
        case south
        case west

        /// The two corners each side runs between, in the order of the
        /// cases: north-west is 0, and the rest go round by the east.
        static let corners = [(0, 1), (1, 2), (3, 2), (0, 3)]
    }

    /// One height's crossings of the cells' sides, joined in pairs, each
    /// pair a stretch of the line across one cell.
    struct Crossings {
        /// A crossing, named by the side it is on, which the two cells
        /// either side of it share: so the stretch through one cell and the
        /// stretch through the next meet at one key.
        struct Place: Hashable, Comparable {
            /// The side's western or northern end.
            let column: Int
            let row: Int
            /// Whether the side runs across (west to east) or down.
            let isAcross: Bool
            /// How far along the side, 0 to 1. Not part of what it is: two
            /// cells work out the same figure for one side.
            let along: Float
            /// Whether the ground is at the line's height or above it at
            /// the side's western or northern end, and below it at the
            /// other. Not part of what it is either.
            let risesToStart: Bool

            init(_ column: Int, _ row: Int, isAcross: Bool, along: Float, risesToStart: Bool) {
                self.column = column
                self.row = row
                self.isAcross = isAcross
                self.along = along
                self.risesToStart = risesToStart
            }

            static func == (lhs: Self, rhs: Self) -> Bool {
                lhs.column == rhs.column && lhs.row == rhs.row && lhs.isAcross == rhs.isAcross
            }

            func hash(into hasher: inout Hasher) {
                hasher.combine(column)
                hasher.combine(row)
                hasher.combine(isAcross)
            }

            var point: CGPoint {
                isAcross
                    ? CGPoint(x: CGFloat(column) + CGFloat(along), y: CGFloat(row))
                    : CGPoint(x: CGFloat(column), y: CGFloat(row) + CGFloat(along))
            }

            /// Along the side, from its lower end to its higher.
            var uphill: CGVector {
                let step: CGFloat = risesToStart ? -1 : 1
                return isAcross ? CGVector(dx: step, dy: 0) : CGVector(dx: 0, dy: step)
            }

            /// The sides read from the north, and along a row from the
            /// west: the order the runs of one height are handed over in.
            static func < (lhs: Self, rhs: Self) -> Bool {
                (lhs.row, lhs.column, lhs.isAcross ? 0 : 1) < (rhs.row, rhs.column, rhs.isAcross ? 0 : 1)
            }
        }

        /// A run of joined crossings: a line's course through the cells.
        struct Joined {
            var places: [Place]
            let isClosed: Bool
        }

        /// For each crossing, the one or two it is joined to.
        private var neighbors: [Place: [Place]] = [:]

        mutating func join(_ from: Place, _ to: Place) {
            guard from != to else { return }
            neighbors[from, default: []].append(to)
            neighbors[to, default: []].append(from)
        }

        /// Every run of joined crossings: the open ones, then the closed
        /// ones, less those too short to be anything but noise. Each has
        /// the higher ground on its left as it goes, and they come in one
        /// order however the crossings were kept: an open run by the
        /// further north of its ends, a closed one from the first side it
        /// crosses, as the sides are read from the north-west.
        func runs() -> [Joined] {
            var visited: Set<Place> = []
            var open: [Joined] = []
            for start in neighbors.filter({ $0.value.count == 1 }).map(\.key).sorted()
            where !visited.contains(start) {
                let places = places(from: start, visited: &visited)
                if places.count > 1 { open.append(Joined(places: Self.uphillOnLeft(places), isClosed: false)) }
            }
            var closed: [Joined] = []
            for start in neighbors.keys where !visited.contains(start) {
                var places = places(from: start, visited: &visited)
                guard places.count >= ReliefContours.shortestLoop,
                      let first = places.indices.min(by: { places[$0] < places[$1] }) else { continue }
                // Round from the first side it crosses, wherever the
                // dictionary began it.
                places.rotate(toStartAt: first)
                closed.append(Joined(places: Self.uphillOnLeft(places, isClosed: true), isClosed: true))
            }
            return open + closed.sorted { lhs, rhs in
                guard let left = lhs.places.first, let right = rhs.places.first else { return false }
                return left < right
            }
        }

        private func places(from start: Place, visited: inout Set<Place>) -> [Place] {
            var run = [start]
            visited.insert(start)
            var current = start
            while let next = neighbors[current]?.first(where: { !visited.contains($0) }) {
                run.append(next)
                visited.insert(next)
                current = next
            }
            return run
        }

        /// `places` in the order that keeps the higher ground on the left
        /// of the way they run, on a picture whose rows run down: as they
        /// are, or turned round, a closed run about its first.
        ///
        /// A crossing's side runs from lower ground to higher, and a line
        /// passes every side it crosses the same way, so each step's turn
        /// from its way to the uphill has one sign all along the run. They
        /// are added up because a step along a side's own line has none.
        private static func uphillOnLeft(_ places: [Place], isClosed: Bool = false) -> [Place] {
            var turn: CGFloat = 0
            for (from, to) in places.adjacentPairs() {
                let step = CGVector(dx: to.point.x - from.point.x, dy: to.point.y - from.point.y)
                for uphill in [from.uphill, to.uphill] {
                    turn += step.dx * uphill.dy - step.dy * uphill.dx
                }
            }
            guard turn > 0 else { return places }
            return isClosed ? Array(places.prefix(1) + places.dropFirst().reversed()) : places.reversed()
        }
    }
}
