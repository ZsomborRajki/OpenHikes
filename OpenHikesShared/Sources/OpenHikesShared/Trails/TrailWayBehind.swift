//
//  TrailWayBehind.swift
//  OpenHikesShared
//
//  Which part of a trail's line is behind the hiker, and where the line is
//  cut to draw that part apart from the way ahead.
//
//  The hiker's share of the route does not land on their dot, because the
//  line is decimated and that shortens switchbacks more than straights. So
//  the cut is made at the place nearest the dot within
//  ``TrailStroke/Pieces/snapShare`` of the share. Nearest alone would pick
//  either pass of an out-and-back, so a place is also charged for its
//  distance along the line (``TrailStroke/Pieces/alongWeight``).
//

import CoreGraphics
import Foundation

public struct TrailWayBehind: Sendable, Equatable {
    /// As a share of the route's length, `0...1`.
    public let position: Double
    /// Whether the walk is going back towards the route's stored start, so that
    /// what is behind it is the route beyond ``position``.
    public let isTowardsStart: Bool

    /// - Parameter position: clamped to `0...1`. One that is not a number reads
    ///   as the start.
    public init(position: Double, isTowardsStart: Bool) {
        self.position = position.isFinite ? position.clamped(to: 0...1) : 0
        self.isTowardsStart = isTowardsStart
    }

    public var fractions: ClosedRange<Double> {
        isTowardsStart ? position...1 : 0...position
    }
}

public enum TrailEndMarks: Sendable, Equatable {
    /// A line that comes back to its start is marked once, as a start.
    case both
    case neither
    /// For a recording's trace, which ends at the hiker, who is marked already.
    case start
}

extension TrailStroke {
    struct Split: Equatable {
        let behind: [[CGPoint]]
        let ahead: [[CGPoint]]
    }
}

extension TrailStroke.Pieces {
    /// How far either side of the position the cut may move to meet the hiker's
    /// dot, as a share of the line.
    static let snapShare: CGFloat = 0.1

    /// What a point along the line, away from the position, costs beside a
    /// point of distance from the dot. Small enough to leave the cut at the dot
    /// on the right pass, large enough that the other pass of a turnaround is
    /// not taken for it.
    static let alongWeight: CGFloat = 0.25

    /// The walked runs cut where the hiker is. The paused stretches are
    /// neither.
    ///
    /// - Parameter fix: where the hiker's dot is drawn, or `nil` to cut exactly
    ///   where the position says.
    func split(at way: TrailWayBehind, near fix: CGPoint?) -> TrailStroke.Split {
        let lengths = walked.map(Self.length(of:))
        let total = lengths.reduce(0, +)
        // A line of no length is drawn whole, at its own width.
        guard total > 0 else { return TrailStroke.Split(behind: walked, ahead: []) }

        let target = CGFloat(way.position) * total
        let reach = total * Self.snapShare
        let window = max(0, target - reach)...min(total, target + reach)
        let cut = fix.flatMap { place(nearest: $0, toward: target, within: window, lengths: lengths) } ?? target

        var before: [[CGPoint]] = []
        var after: [[CGPoint]] = []
        var offset: CGFloat = 0
        for (run, length) in zip(walked, lengths) {
            let end = offset + length
            if cut >= end {
                before.append(run)
            } else if cut <= offset {
                after.append(run)
            } else {
                let halves = Self.cut(run, at: cut - offset)
                before.append(halves.head)
                after.append(halves.tail)
            }
            offset = end
        }
        return way.isTowardsStart
            ? TrailStroke.Split(behind: after, ahead: before)
            : TrailStroke.Split(behind: before, ahead: after)
    }

    /// How far along the walked runs the cheapest place inside `window` is:
    /// near `fix`, and near `target` along the line.
    private func place(
        nearest fix: CGPoint,
        toward target: CGFloat,
        within window: ClosedRange<CGFloat>,
        lengths: [CGFloat]
    ) -> CGFloat? {
        var best: (along: CGFloat, cost: CGFloat)?
        var offset: CGFloat = 0
        for (run, length) in zip(walked, lengths) {
            defer { offset += length }
            var start = offset
            for (from, to) in zip(run, run.dropFirst()) {
                let leg = hypot(to.x - from.x, to.y - from.y)
                defer { start += leg }
                guard leg > 0, start <= window.upperBound, start + leg >= window.lowerBound else { continue }
                let share = ((fix.x - from.x) * (to.x - from.x) + (fix.y - from.y) * (to.y - from.y)) / (leg * leg)
                let along = (start + share.clamped(to: 0...1) * leg).clamped(to: window)
                let place = Self.point(from: from, to: to, share: (along - start) / leg)
                let cost = hypot(fix.x - place.x, fix.y - place.y) + abs(along - target) * Self.alongWeight
                if cost < best?.cost ?? .infinity { best = (along, cost) }
            }
        }
        return best?.along
    }

    /// Both halves hold the cut itself, so the two meet.
    private static func cut(_ run: [CGPoint], at distance: CGFloat) -> (head: [CGPoint], tail: [CGPoint]) {
        var traveled: CGFloat = 0
        for index in run.indices.dropLast() {
            let from = run[index]
            let to = run[index + 1]
            let leg = hypot(to.x - from.x, to.y - from.y)
            if leg > 0, traveled + leg >= distance {
                let place = point(from: from, to: to, share: (distance - traveled) / leg)
                return (Array(run[...index]) + [place], [place] + Array(run[(index + 1)...]))
            }
            traveled += leg
        }
        return (run, [])
    }

    private static func point(from: CGPoint, to: CGPoint, share: CGFloat) -> CGPoint {
        CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share)
    }

    private static func length(of run: [CGPoint]) -> CGFloat {
        zip(run, run.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }
}
