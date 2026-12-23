//
//  RouteHitTest.swift
//  OpenHikes
//
//  Which line a thumb landed on, because MapKit has no notion of tapping an
//  overlay. The nearest line within the tolerance wins, whatever the order.
//
//  Measured in screen points, because the tolerance is a thumb's: a distance on
//  the glass. Map points are cheaper and exact under rotation, but 48% off at
//  the edges of a tilted map.
//
//  Exact only on a flat map. Over terrain MapKit drapes the line over the
//  ground, and `convert` still projects onto a flat one: 170 points apart for a
//  point 800 m down a face at 35° of tilt. MapKit offers no projection that
//  knows the ground.

import Algorithms
import CoreGraphics

nonisolated enum RouteHitTest {
    /// The index of the line nearest `point`, or `nil` when none is within
    /// `tolerance`. Both in the same coordinate space.
    static func nearest(
        to point: CGPoint,
        among lines: [[CGPoint]],
        tolerance: CGFloat
    ) -> Int? {
        var best: Int?
        var bestDistance = tolerance
        for (index, line) in lines.enumerated() {
            guard let distance = distance(from: point, to: line) else { continue }
            // `<=` for the first and `<` after it: a line exactly on the tolerance
            // is a hit, and one exactly as close as an earlier one is not nearer.
            guard distance <= bestDistance, best == nil || distance < bestDistance else { continue }
            best = index
            bestDistance = distance
        }
        return best
    }

    /// How far `point` is from the nearest part of `line`, or `nil` for a line
    /// with nothing in it.
    static func distance(from point: CGPoint, to line: [CGPoint]) -> CGFloat? {
        guard let first = line.first else { return nil }
        guard line.count > 1 else { return hypot(point.x - first.x, point.y - first.y) }
        var nearest = CGFloat.greatestFiniteMagnitude
        for (start, end) in line.adjacentPairs() {
            nearest = min(nearest, distance(from: point, toSegmentFrom: start, to: end))
        }
        return nearest
    }

    /// How far `point` is from the segment between `start` and `end`, and not from
    /// the infinite line through it: a tap past a trail's end is not on the trail.
    static func distance(
        from point: CGPoint,
        toSegmentFrom start: CGPoint,
        to end: CGPoint
    ) -> CGFloat {
        let run = CGPoint(x: end.x - start.x, y: end.y - start.y)
        let lengthSquared = run.x * run.x + run.y * run.y
        // Two projected points on the same pixel, which any zoomed-out route has
        // plenty of.
        guard lengthSquared > 0 else {
            return hypot(point.x - start.x, point.y - start.y)
        }
        let offset = CGPoint(x: point.x - start.x, y: point.y - start.y)
        let alongSegment = min(max((offset.x * run.x + offset.y * run.y) / lengthSquared, 0), 1)
        let closest = CGPoint(
            x: start.x + alongSegment * run.x,
            y: start.y + alongSegment * run.y
        )
        return hypot(point.x - closest.x, point.y - closest.y)
    }
}
