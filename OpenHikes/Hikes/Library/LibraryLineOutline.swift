//
//  LibraryLineOutline.swift
//  OpenHikes
//
//  A hike's line thinned until the map can afford every hike in the library at
//  once: at most ``maximumPoints`` points, cut at its pauses. Two passes, in
//  metres on a plane of the run's own, so that the search is arithmetic rather
//  than trigonometry per point:
//
//  1. A point closer than ``minimumSpacingMeters`` to the last one kept goes.
//     That is most of a recording and none of its shape.
//  2. The rest is cut to the budget by Ramer–Douglas–Peucker run the other way
//     round: the span whose farthest point is farthest from it is split next,
//     until the budget is spent. It is one pass, where
//     ``CommunityRouteOutline``'s doubled tolerance is one per doubling, and a
//     library is read at every launch.
//
//  Both measure against the segment, never the line through its ends, on which
//  an out-and-back's turnaround would lie.
//
//  Nothing bounds how many pauses a GPX file holds, and every run keeps both of
//  its ends. So only the ``pauseBudget`` longest stay breaks and the rest are
//  folded into the line, which is what makes ``maximumPoints`` a bound.
//

import Algorithms
import CoreLocation
import HeapModule
import OpenHikesData
import OpenHikesShared

nonisolated enum LibraryLineOutline {
    /// The most points across all of a hike's runs: enough that switchbacks
    /// read as switchbacks with a valley on screen, few enough that a library
    /// of hundreds is a few megabytes and a tap measures it in milliseconds.
    static let maximumPoints = 256

    /// Each costs two points of ``maximumPoints``, so this leaves most of the
    /// budget to the shape.
    static let pauseBudget = 32

    static let minimumSpacingMeters: Double = 4

    /// How far a point has to be from the line that would replace it to be
    /// worth a point of the budget.
    static let toleranceFloorMeters: Double = 2

    /// Runs of two points or more, in order, or none for a route with no line.
    static func runs(
        of route: [RouteCoordinate],
        maximumPoints: Int = Self.maximumPoints,
        pauseBudget: Int = Self.pauseBudget
    ) -> [[CLLocationCoordinate2D]] {
        // No more breaks than the points can pay for.
        let affordable = max(0, min(pauseBudget, (maximumPoints - 2) / 2))
        let spaced = keptRuns(of: route, pauseBudget: affordable).compactMap { range in
            let points = spacedOut(route[range])
            return points.count > 1 ? points : nil
        }
        return fitted(spaced, maximumPoints: maximumPoints)
    }

    /// The route's walked runs, with every pause past the `pauseBudget` longest
    /// folded back into the line. Longest by the gap on the ground, ties to the
    /// earlier, so that the same route always cuts the same way.
    static func keptRuns(of route: [RouteCoordinate], pauseBudget: Int) -> [Range<Int>] {
        let runs = route.trailRuns
        guard runs.pausedLegs.count > pauseBudget else { return runs.walkedRuns }
        let gaps = runs.pausedLegs.map { leg in
            let gap = RouteGeometry.distanceMeters(from: route[leg].clCoordinate, to: route[leg + 1].clCoordinate)
            return gap.isFinite ? gap : 0
        }
        // Ranked so the earlier of two equal gaps is the greater.
        let kept = runs.pausedLegs.indices
            .max(count: max(0, pauseBudget)) { gaps[$0] != gaps[$1] ? gaps[$0] < gaps[$1] : $0 > $1 }
            // A pause is named by the point it arrives at: see ``TrailRuns``.
            .map { runs.pausedLegs[$0] + 1 }
        return TrailRuns(pointCount: route.count, pauseIndices: kept).walkedRuns
    }

    /// The run's valid points, less those too close to the point kept before
    /// them. The last is kept whatever, so the line ends where the walk did.
    static func spacedOut(_ points: some Collection<RouteCoordinate>) -> [CLLocationCoordinate2D] {
        let spacing = minimumSpacingMeters * minimumSpacingMeters
        var kept: [CLLocationCoordinate2D] = []
        var dropped: CLLocationCoordinate2D?
        for point in points {
            let coordinate = point.clCoordinate
            guard CLLocationCoordinate2DIsValid(coordinate) else { continue }
            if let last = kept.last {
                let offset = RouteGeometry.localOffset(from: last, to: coordinate)
                guard offset.x * offset.x + offset.y * offset.y >= spacing else {
                    dropped = coordinate
                    continue
                }
            }
            kept.append(coordinate)
            dropped = nil
        }
        if let dropped { kept.append(dropped) }
        return kept
    }

    static func fitted(_ runs: [[CLLocationCoordinate2D]], maximumPoints: Int) -> [[CLLocationCoordinate2D]] {
        guard runs.reduce(0, { $0 + $1.count }) > maximumPoints else { return runs }
        let planes = runs.map { run in run.map { Plane.Point(RouteGeometry.localOffset(from: run[0], to: $0)) } }
        var keep = runs.map { run in run.indices.map { $0 == 0 || $0 == run.count - 1 } }
        var spent = runs.count * 2
        var spans = Heap<Span>()
        for (run, plane) in planes.enumerated() {
            if let span = Span(run: run, first: 0, last: plane.count - 1, in: plane) { spans.insert(span) }
        }
        while spent < maximumPoints, let span = spans.popMax(), span.error > toleranceFloorMeters {
            keep[span.run][span.farthest] = true
            spent += 1
            let plane = planes[span.run]
            if let left = Span(run: span.run, first: span.first, last: span.farthest, in: plane) {
                spans.insert(left)
            }
            if let right = Span(run: span.run, first: span.farthest, last: span.last, in: plane) {
                spans.insert(right)
            }
        }
        return zip(runs, keep).map { run, kept in
            zip(run, kept).compactMap { point, isKept in isKept ? point : nil }
        }
    }
}

// MARK: - The search

nonisolated private extension LibraryLineOutline {
    /// Metres east and north of a run's first point.
    enum Plane {
        struct Point {
            let east: Double
            let north: Double

            init(_ offset: (x: Double, y: Double)) {
                east = offset.x
                north = offset.y
            }
        }

        /// From the nearest point *on* the segment, clamped to its ends.
        static func distance(of point: Point, from start: Point, to end: Point) -> Double {
            let east = end.east - start.east
            let north = end.north - start.north
            let lengthSquared = east * east + north * north
            let projection = (point.east - start.east) * east + (point.north - start.north) * north
            let along = lengthSquared > 0 ? min(max(projection / lengthSquared, 0), 1) : 0
            return hypot(point.east - (start.east + along * east), point.north - (start.north + along * north))
        }
    }

    /// The points between two kept ones, and the one farthest from the segment
    /// that would replace them.
    struct Span: Comparable {
        let error: Double
        let run: Int
        let first: Int
        let last: Int
        let farthest: Int

        init?(run: Int, first: Int, last: Int, in plane: [Plane.Point]) {
            guard last > first + 1 else { return nil }
            var farthestIndex = first + 1
            var largest = -1.0
            for index in (first + 1)..<last {
                let distance = Plane.distance(of: plane[index], from: plane[first], to: plane[last])
                if distance > largest {
                    largest = distance
                    farthestIndex = index
                }
            }
            error = largest
            self.run = run
            self.first = first
            self.last = last
            farthest = farthestIndex
        }

        /// By error, then the earlier span first, so that the same line always
        /// thins the same way.
        static func < (lhs: Self, rhs: Self) -> Bool {
            if lhs.error != rhs.error { return lhs.error < rhs.error }
            if lhs.run != rhs.run { return lhs.run > rhs.run }
            return lhs.first > rhs.first
        }
    }
}
