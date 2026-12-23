//
//  CommunityRouteOverlap.swift
//  OpenHikes
//
//  Whether two routes are the same walk, asked as *coverage*: how much of the
//  route about to be published lies on ground the other one already covers.
//
//  Asymmetric on purpose. A short walk along the start of a published traverse
//  is a duplicate of part of it, and the traverse is no duplicate of the short
//  walk. Intersection over union would call the two unrelated.
//
//  A leg the recording was paused across is not trail, because nobody walked
//  it (``RouteBoundary``): a drive between two pieces would cover a different
//  hike along that road.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated enum CommunityRouteOverlap {
    /// How far off a line a point may be and still count as on it. Wide,
    /// because it has to absorb how two recordings of one path differ: opposite
    /// sides of a track, a switchback cut on one pass, two traces wandering
    /// through a wood. Too tight and nothing is ever found, which nobody would
    /// notice.
    static let toleranceMeters: Double = 40

    /// How much of a route has to be covered ground before it is a duplicate.
    /// Two walks from one car park share an approach, and a there-and-back
    /// shares more with the loop it is half of. Both are still worth telling
    /// apart.
    static let duplicateFraction: Double = 0.8

    /// At most this many points of the new route are tested, evenly spaced
    /// through it.
    static let sampleLimit = 400

    /// The share of `route` that lies within ``toleranceMeters`` of `other`:
    /// each walked leg of `other` crosses off the samples beside it.
    ///
    /// All of it in the flat plane at `other`'s first point, which misreads a
    /// distance east–west the further north or south of that point it is: the
    /// tolerance is 0.3 m out after 40 km at 47° north and 1.4 m at 80°.
    static func coverage(of route: [RouteCoordinate], by other: [RouteCoordinate]) -> Double {
        guard !route.isEmpty, let origin = other.first?.clCoordinate else { return 0 }
        func offset(_ point: RouteCoordinate) -> CGPoint {
            let meters = RouteGeometry.localOffset(from: origin, to: point.clCoordinate)
            return CGPoint(x: meters.x, y: meters.y)
        }

        let sampled = sample(route, limit: sampleLimit)
        // West to east, so that a leg finds the few samples beside it by
        // bisection: another walk in the same hills crosses none of them off,
        // and would measure all 400 against every leg. A place that is no
        // number has no order, and is nowhere near anything.
        var uncovered = sampled.map(offset).filter { !$0.x.isNaN && !$0.y.isNaN }.sorted { $0.x < $1.x }
        let readable = uncovered.count

        for piece in other.trailRuns.pieces {
            // From the piece's first point to itself, so that a lone fix
            // between two pauses is a leg of no length.
            var start = offset(other[piece.lowerBound])
            for point in other[piece] {
                let end = offset(point)
                crossOff(&uncovered, beside: PlaneSegment(start: start, end: end))
                start = end
            }
        }
        return Double(readable - uncovered.count) / Double(sampled.count)
    }

    /// Whether `route` retraces `other` closely enough to be a second listing
    /// of one trail.
    static func isDuplicate(_ route: [RouteCoordinate], of other: [RouteCoordinate]) -> Bool {
        coverage(of: route, by: other) >= duplicateFraction
    }
}

nonisolated private extension CommunityRouteOverlap {
    /// At most `limit` points, evenly spaced through `route`, always with the
    /// first and the last: the ends are where two walks most often differ.
    static func sample(_ route: [RouteCoordinate], limit: Int) -> [RouteCoordinate] {
        guard route.count > limit else { return route }
        let step = Double(route.count - 1) / Double(limit - 1)
        return (0..<limit).map { route[Int((Double($0) * step).rounded())] }
    }

    /// Removes every point within ``toleranceMeters`` of `leg` from `points`,
    /// which are in order of `x`.
    static func crossOff(_ points: inout [CGPoint], beside leg: PlaneSegment) {
        let west = min(leg.start.x, leg.end.x) - toleranceMeters
        let east = max(leg.start.x, leg.end.x) + toleranceMeters
        var index = points.partitioningIndex { $0.x >= west }
        while index < points.count, points[index].x <= east {
            if leg.squaredDistance(to: points[index]) <= toleranceMeters * toleranceMeters {
                points.remove(at: index)
            } else {
                index += 1
            }
        }
    }
}
