//
//  ReliefContours.swift
//  OpenHikes
//
//  The lines along which a tile's ground is at one height, traced through
//  the same heights its relief is shaded from (``ReliefHeights``): every
//  so many metres a line, and every few lines a heavier one.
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

import CoreGraphics
import Foundation

nonisolated enum ReliefContours {
    // swiftlint:disable no_magic_numbers
    /// How a map's contour lines look. Every figure is named by the zoom or
    /// the property it is the value of.
    struct Look: Sendable {
        var plain: VectorTileStyle.Line
        var index: VectorTileStyle.Line

        /// How far apart in height the lines are at `zoom`, in metres, and
        /// every how many of them one is heavier; `nil` where none are
        /// drawn.
        func interval(atZoom zoom: Int) -> (every: Double, index: Int)? {
            switch zoom {
            case ..<12: nil
            case 12: (100, 5)
            case 13: (50, 4)
            case 14: (20, 5)
            default: (10, 5)
            }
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

    /// The lines of `heights`, in samples: a sample's own place is its
    /// column and row, the first of the margin's being 0. Lines every
    /// `every` metres, each `indexEvery`-th of them in `index` and the rest
    /// in `plain`.
    static func lines(
        of heights: ReliefHeights,
        every: Double,
        indexEvery: Int
    ) -> (plain: CGPath, index: CGPath) {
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
        for (level, found) in crossings {
            found.add(to: level.isMultiple(of: indexEvery) ? index : plain)
        }
        return (plain, index)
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
            case .north:
                Crossings.Place(column, row, isAcross: true, along: Self.share(northWest, northEast, height))
            case .south:
                Crossings.Place(column, row + 1, isAcross: true, along: Self.share(southWest, southEast, height))
            case .west:
                Crossings.Place(column, row, isAcross: false, along: Self.share(northWest, southWest, height))
            case .east:
                Crossings.Place(column + 1, row, isAcross: false, along: Self.share(northEast, southEast, height))
            }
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
        struct Place: Hashable {
            /// The side's western or northern end.
            let column: Int
            let row: Int
            /// Whether the side runs across (west to east) or down.
            let isAcross: Bool
            /// How far along the side, 0 to 1. Not part of what it is: two
            /// cells work out the same figure for one side.
            let along: Float

            init(_ column: Int, _ row: Int, isAcross: Bool, along: Float) {
                self.column = column
                self.row = row
                self.isAcross = isAcross
                self.along = along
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
        }

        /// For each crossing, the one or two it is joined to.
        private var neighbors: [Place: [Place]] = [:]

        mutating func join(_ from: Place, _ to: Place) {
            guard from != to else { return }
            neighbors[from, default: []].append(to)
            neighbors[to, default: []].append(from)
        }

        /// Every run of joined crossings, as a line of `path`: the open
        /// ones from an end, then the closed ones, less those too short to
        /// be anything but noise.
        func add(to path: CGMutablePath) {
            var visited: Set<Place> = []
            let ends = neighbors.filter { $0.value.count == 1 }.map(\.key)
            for start in ends where !visited.contains(start) {
                let run = run(from: start, visited: &visited)
                if run.count > 1 { path.addLines(between: run.map(\.point)) }
            }
            for start in neighbors.keys where !visited.contains(start) {
                let run = run(from: start, visited: &visited)
                guard run.count >= ReliefContours.shortestLoop else { continue }
                path.addLines(between: run.map(\.point))
                path.closeSubpath()
            }
        }

        private func run(from start: Place, visited: inout Set<Place>) -> [Place] {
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
    }
}
