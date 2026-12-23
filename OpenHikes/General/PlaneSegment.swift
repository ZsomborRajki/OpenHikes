//
//  PlaneSegment.swift
//  OpenHikes
//
//  How far a point is from a straight piece of a line, on a flat plane: screen
//  points, map points, a tile's pixels or metres round a place. Degrees on the
//  globe are `RouteGeometry`'s.
//

import CoreGraphics
import OpenHikesShared

nonisolated struct PlaneSegment {
    let start: CGPoint
    let end: CGPoint

    /// How far `point` is from the nearest point of the segment, and not from
    /// the infinite line through it: past an end, that end is the nearest.
    func distance(to point: CGPoint) -> CGFloat {
        nearest(to: point).distance
    }

    /// ``distance(to:)`` squared, for a caller that compares it with a squared
    /// limit once a point: it takes no root.
    func squaredDistance(to point: CGPoint) -> CGFloat {
        let offset = closest(to: point).offset
        return offset.dx * offset.dx + offset.dy * offset.dy
    }

    /// The point of the segment nearest `point`: how far along it, 0…1, and
    /// how far away.
    func nearest(to point: CGPoint) -> (fraction: CGFloat, distance: CGFloat) {
        let (fraction, offset) = closest(to: point)
        return (fraction, hypot(offset.dx, offset.dy))
    }

    private func closest(to point: CGPoint) -> (fraction: CGFloat, offset: CGVector) {
        let run = CGVector(dx: end.x - start.x, dy: end.y - start.y)
        let lengthSquared = run.dx * run.dx + run.dy * run.dy
        // A segment of no length is its start. So is one whose end MapKit could
        // not project, which has no length that compares.
        guard lengthSquared > 0 else {
            return (0, CGVector(dx: start.x - point.x, dy: start.y - point.y))
        }
        let projection = (point.x - start.x) * run.dx + (point.y - start.y) * run.dy
        let fraction = (projection / lengthSquared).clamped(to: 0...1)
        return (
            fraction,
            CGVector(dx: start.x + fraction * run.dx - point.x, dy: start.y + fraction * run.dy - point.y)
        )
    }
}
