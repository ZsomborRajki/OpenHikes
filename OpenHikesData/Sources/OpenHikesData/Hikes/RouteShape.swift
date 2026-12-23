//
//  RouteShape.swift
//  OpenHikesData
//
//  Whether a walked line is a loop, goes out and comes back the way it went, or
//  ends somewhere else. A recording is named for it (the app's
//  `RecordingTitle`), so two ends that meet are not enough, as they are for a
//  curated trail (the app's `TrailShape`): a walk can come back along the
//  ground it went out on.
//
//  Out and back takes three tests:
//
//  - **Halves.** The second half of the length is laid over the first, and at
//    least half of it runs on ground the first covered. Half, because a loop
//    often shares its way in and out. Not the farthest point from the start,
//    which a path that bends back on itself reaches long before the walk turns
//    round.
//  - **Ground, not points.** Both halves are sampled at one spacing. The first
//    half's samples are filed in cells twice the spacing across, and a sample
//    of the second is on covered ground when its cell or one beside it holds
//    any: that takes in two passes along one path under trees, and leaves out a
//    path across a stream.
//  - **Back, not round again.** It must also head the other way, in the
//    opposite one of eight compass sectors or one beside it, or a second lap of
//    a loop would count as a way back.

import Algorithms
import CoreLocation
import Foundation
import OpenHikesShared

/// What kind of line a walk drew.
nonisolated public enum RouteShape: Hashable, Sendable {
    /// Ends where it began, by other ground than it set out on.
    case loop
    /// Ends where it began, the way it came.
    case outAndBack
    /// Ends somewhere else.
    case pointToPoint

    /// The leg a pause opened: from the last point before it to the first after
    /// it. One that moved the walk further than two ends of a loop may be
    /// apart, by a cable car or a shuttle, leaves it no shape, because nothing
    /// it walked is known to close.
    public struct PausedLeg: Sendable {
        public var from: CLLocationCoordinate2D
        public var to: CLLocationCoordinate2D

        public init(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) {
            self.from = from
            self.to = to
        }

        /// Whether the walk went on from about where it stopped. A leg that
        /// cannot be measured has not shown that it did.
        var keepsTheWalkInPlace: Bool {
            RouteGeometry.distanceMeters(from: from, to: to) <= RouteShape.closingToleranceMeters
        }
    }

    /// How far apart a line's two ends may be for it to have come back: across
    /// a car park. The figure a curated trail's shape is read by too.
    public static let closingToleranceMeters: Double = 150
    /// The share of the way back that has to run along the way out for the
    /// walk to be out and back.
    static let retracedShare = 0.5
    /// How far apart the samples along the line are, where the line is short
    /// enough to afford it.
    static let sampleSpacingMeters: Double = 10
    /// The most samples one line is cut into, so that a line of any length
    /// costs the same.
    static let maximumSamples = 20_000
    /// A cell of the grid, in spacings: wide enough that two samples one
    /// spacing apart are never further than a cell from each other.
    private static let cellSpacings: Double = 2

    /// The shape of a saved route, with the legs its pauses opened.
    public static func of(route: [RouteCoordinate]) -> Self? {
        of(
            route.map(\.clCoordinate),
            pausedLegs: route.trailRuns.pausedLegs.map { leg in
                PausedLeg(from: route[leg].clCoordinate, to: route[leg + 1].clCoordinate)
            }
        )
    }

    /// The shape of the line through `coordinates`, or `nil` for a line too
    /// slight to have one: fewer than two points, or one that never went
    /// further from its start than ``closingToleranceMeters``.
    ///
    /// - Parameter pausedLegs: The legs of the line its pauses opened. One that
    ///   moved the walk leaves it no shape.
    public static func of(
        _ coordinates: [CLLocationCoordinate2D],
        pausedLegs: [PausedLeg] = []
    ) -> Self? {
        guard let start = coordinates.first, let end = coordinates.last, coordinates.count > 1,
              pausedLegs.allSatisfy(\.keepsTheWalkInPlace) else {
            return nil
        }
        let gap = RouteGeometry.distanceMeters(from: start, to: end)
        // A coordinate that is not a number measures as one.
        guard gap.isFinite else { return nil }
        guard gap <= closingToleranceMeters else { return .pointToPoint }
        let line = coordinates
            .map { RouteGeometry.localOffset(from: start, to: $0) }
            .filter { $0.x.isFinite && $0.y.isFinite }
        let reach = line.reduce(0) { max($0, hypot($1.x, $1.y)) }
        guard reach > closingToleranceMeters else { return nil }

        let length = line.adjacentPairs().reduce(0) { total, leg in
            total + hypot(leg.1.x - leg.0.x, leg.1.y - leg.0.y)
        }
        let spacing = max(sampleSpacingMeters, length / Double(maximumSamples))
        let samples = samples(along: line, every: spacing)
        let wayOut = samples.prefix(samples.count / 2)
        let wayBack = samples.dropFirst(samples.count / 2)
        guard !wayBack.isEmpty else { return nil }

        let cellSize = spacing * cellSpacings
        var covered: [Cell: Headings] = [:]
        for index in wayOut.indices {
            covered[Cell(samples[index], size: cellSize), default: []].insert(heading(at: index, in: samples))
        }
        let retraced = wayBack.indices.count { index in
            let against = heading(at: index, in: samples).against
            return Cell(samples[index], size: cellSize).anyInNeighborhood { cell in
                covered[cell].map { !$0.isDisjoint(with: against) } ?? false
            }
        }
        return Double(retraced) >= Double(wayBack.count) * retracedShare ? .outAndBack : .loop
    }

    /// The way the line heads at one of its samples: from the sample before
    /// it to the sample after, so one wandering sample turns it less.
    private static func heading(at index: Int, in samples: [(x: Double, y: Double)]) -> Headings {
        let from = samples[max(index - 1, samples.startIndex)]
        let to = samples[min(index + 1, samples.endIndex - 1)]
        return Headings(angle: atan2(to.y - from.y, to.x - from.x))
    }

    /// One point every `spacing` meters of the line's own length, its first
    /// included.
    private static func samples(
        along line: [(x: Double, y: Double)],
        every spacing: Double
    ) -> [(x: Double, y: Double)] {
        guard let first = line.first else { return [] }
        var samples = [first]
        // How far along the leg in hand the next sample falls.
        var untilNext = spacing
        for (from, to) in line.adjacentPairs() {
            let legLength = hypot(to.x - from.x, to.y - from.y)
            guard legLength > 0 else { continue }
            while untilNext <= legLength {
                let fraction = untilNext / legLength
                samples.append((
                    x: from.x + (to.x - from.x) * fraction,
                    y: from.y + (to.y - from.y) * fraction
                ))
                untilNext += spacing
            }
            untilNext -= legLength
        }
        return samples
    }

    /// Compass sectors a line heads in, eighths of a turn.
    private struct Headings: OptionSet {
        private static let sectors = 8
        /// The opposite sector and the ones either side of it.
        private static let againstSteps = 3...5

        let rawValue: UInt8

        init(rawValue: UInt8) {
            self.rawValue = rawValue
        }

        /// The one sector `angle`, in radians from east, falls in.
        init(angle: Double) {
            let turn = (angle + .pi) / (2 * .pi)
            let sector = Int((turn * Double(Self.sectors)).rounded(.down))
            self.init(sector: sector)
        }

        private init(sector: Int) {
            let wrapped = (sector % Self.sectors + Self.sectors) % Self.sectors
            self.init(rawValue: 1 << UInt8(wrapped))
        }

        /// The sectors a line heading this way meets a line coming back in.
        /// Read of a single sector.
        var against: Self {
            let sector = rawValue.trailingZeroBitCount
            return Self.againstSteps.reduce(into: []) { headings, step in
                headings.insert(Self(sector: sector + step))
            }
        }
    }

    /// One square of the grid the way out is filed in.
    private struct Cell: Hashable {
        let column: Int
        let row: Int

        init(column: Int, row: Int) {
            self.column = column
            self.row = row
        }

        init(_ point: (x: Double, y: Double), size: Double) {
            self.init(column: Int((point.x / size).rounded(.down)), row: Int((point.y / size).rounded(.down)))
        }

        /// Whether this cell, or one of the eight around it, is one `isMatch`
        /// holds for.
        func anyInNeighborhood(where isMatch: (Self) -> Bool) -> Bool {
            for columnStep in -1...1 {
                for rowStep in -1...1 where isMatch(Self(column: column + columnStep, row: row + rowStep)) {
                    return true
                }
            }
            return false
        }
    }
}
