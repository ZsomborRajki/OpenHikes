//
//  TrailWayBehind.swift
//  OpenHikesShared
//
//  Which part of a trail's line is behind the hiker, and where the line is
//  cut to draw that part apart from the way ahead.
//
//  The Trail widget draws the way behind at the line's own width and the way
//  ahead thinner, and fills its elevation ribbon up to the hiker by the same
//  reading, so the map and the ribbon cannot disagree about where the hiker
//  has got to.
//
//  ## Why the cut is found twice
//
//  The payload says how far along the route the hiker is, as a share of its
//  length. The line the widget holds is that route decimated, and a stride
//  through a route's points shortens its switchbacks more than its straights,
//  so the same share of the drawn line can be a few points of screen away
//  from the dot the widget draws at the hiker's own coordinate. A bold line
//  that stopped short of the dot, or ran on past it, would read as a mistake.
//
//  So the share only says *whereabouts* on the line the hiker is, and the cut
//  is made at the place nearest the dot within ``TrailStroke/Pieces/snapShare``
//  of it. Whereabouts is what the share is needed for: an out-and-back runs
//  along the same ground twice, and nearest alone would pick either pass.
//
//  Both passes can be within that reach too: a turnaround shorter than it,
//  a spur, a lollipop's stick. There the dot is as near the one pass as the
//  other, and which is nearer is decided by a point of decimation. So a
//  place is charged for how far along the line it is from where the share
//  says (``TrailStroke/Pieces/alongWeight``): nothing on the pass the hiker
//  is on, where the two agree to within a few points, and more than the
//  passes are apart on the other one.
//

import CoreGraphics
import Foundation

/// The part of a route behind the hiker, by where they are along it and
/// which way they are going.
public struct TrailWayBehind: Sendable, Equatable {
    /// Where the hiker is along the route, as a share of its length, `0...1`.
    public let position: Double
    /// Whether the walk is going back towards the route's stored start, so
    /// that what is behind it is the route beyond ``position``.
    public let isTowardsStart: Bool

    /// - Parameter position: clamped to `0...1`. One that is not a number
    ///   reads as the start, where nothing is behind.
    public init(position: Double, isTowardsStart: Bool) {
        self.position = position.isFinite ? position.clamped(to: 0...1) : 0
        self.isTowardsStart = isTowardsStart
    }

    /// The shares of the route's length that are behind the hiker.
    public var fractions: ClosedRange<Double> {
        isTowardsStart ? position...1 : 0...position
    }
}

/// Which ends of a line are marked on it.
public enum TrailEndMarks: Sendable, Equatable {
    /// The start and the end. A line that comes back to its start is marked
    /// once, as a start.
    case both
    case neither
    /// The start alone, for a line still being drawn: a recording's trace
    /// ends at the hiker, who is marked already.
    case start
}

extension TrailStroke {
    /// A line's walked runs cut where the hiker is.
    struct Split: Equatable {
        let behind: [[CGPoint]]
        let ahead: [[CGPoint]]
    }
}

extension TrailStroke.Pieces {
    /// How far either side of where the position puts the hiker the cut may
    /// move to meet their dot, as a share of the line. See the file header.
    static let snapShare: CGFloat = 0.1

    /// What a point along the line, away from where the position puts the
    /// hiker, costs a place beside a point of distance from their dot. Small
    /// enough to leave the cut at the dot on the pass they are on: on a
    /// straight line the nearest place is still the cheapest. Large enough
    /// that the other pass of a turnaround, a few points nearer and tens of
    /// points further along, is not taken for it.
    static let alongWeight: CGFloat = 0.25

    /// The walked runs cut where the hiker is, into the way behind and the
    /// way ahead. The paused stretches are neither, and are drawn as before.
    ///
    /// - Parameter fix: where the hiker's dot is drawn, or `nil` to cut
    ///   exactly where the position says.
    func split(at way: TrailWayBehind, near fix: CGPoint?) -> TrailStroke.Split {
        let lengths = walked.map(Self.length(of:))
        let total = lengths.reduce(0, +)
        // A line of no length has nowhere to be cut. It is drawn whole, at
        // the line's own width.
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

    /// How far along the walked runs, end to end, the place nearest `fix`
    /// is, looking only at the stretch of them inside `window`, and counting
    /// against each place how far along the line it is from `target`: see
    /// ``alongWeight``.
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

    /// `run` cut `distance` along it: the points up to the cut and the points
    /// from it, each holding the cut itself, so the two meet.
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
