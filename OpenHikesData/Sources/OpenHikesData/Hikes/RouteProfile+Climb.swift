//
//  RouteProfile+Climb.swift
//  OpenHikesData
//
//  What one stretch of a route climbs and drops.
//
//  Read from every height the route has, never from ``RouteProfile/samples``,
//  whose thinning drops the rises between two plotted points.
//
//  The build notes, at each height, what the route's own
//  ``ElevationAccumulator`` had counted by then. A stretch's climb is the
//  difference between its last height's mark and its first's, cheap enough to
//  ask several times per matched fix. So the whole route agrees with
//  ``RouteProfile/elevation``, stretches that meet at a height add up, and a
//  pause needs no lookup, because the count already ended its run there.
//
//  It differs from a fresh count over the stretch at the stretch's start: this
//  one carries on the route's run instead of judging the first few metres for
//  itself. The two differ by less than twice
//  ``ElevationAccumulator/reversalThresholdMeters``.
//

import Algorithms
import Foundation
import OpenHikesShared

nonisolated public extension RouteProfile {
    /// The ascent and descent between two distances along the route, walked
    /// from the lower towards the higher, or `nil` when fewer than two heights
    /// fall inside it. A pause ends the run, so the rise across one is left
    /// out. O(log n).
    func climb(from start: Double, to end: Double) -> (gainMeters: Double, lossMeters: Double)? {
        let lower = min(start, end)
        let upper = max(start, end)
        let first = climbMarks.partitioningIndex { $0.distanceMeters >= lower }
        let past = climbMarks[first...].partitioningIndex { $0.distanceMeters > upper }
        guard past - first >= 2 else { return nil }
        let entry = climbMarks[first]
        let exit = climbMarks[past - 1]
        // The count never goes down, so neither difference is below zero.
        return (exit.gainMeters - entry.gainMeters, exit.lossMeters - entry.lossMeters)
    }

    /// What `stretches` climb and drop between them, added up. `nil` when none
    /// of them had two heights to compare.
    func climb(over stretches: [ClosedRange<Double>]) -> (gainMeters: Double, lossMeters: Double)? {
        let climbs = stretches.compactMap { climb(from: $0.lowerBound, to: $0.upperBound) }
        guard !climbs.isEmpty else { return nil }
        return climbs.reduce((gainMeters: 0, lossMeters: 0)) { total, climb in
            (total.gainMeters + climb.gainMeters, total.lossMeters + climb.lossMeters)
        }
    }

    /// What a walk climbed and dropped over the stretches it covered, each the
    /// way it was walked: one walked back towards the route's start is turned
    /// round, since a descent walked uphill is an ascent. A stretch walked
    /// there and back is climbed both ways. `nil` when no stretch had two
    /// heights to compare.
    func climb(walking coverage: TrailWalkCoverage) -> (gainMeters: Double, lossMeters: Double)? {
        let onward = climb(over: coverage.walkedTowardsEnd)
        let back = climb(over: coverage.walkedTowardsStart)
        guard onward != nil || back != nil else { return nil }
        return (
            (onward?.gainMeters ?? 0) + (back?.lossMeters ?? 0),
            (onward?.lossMeters ?? 0) + (back?.gainMeters ?? 0)
        )
    }
}

nonisolated extension RouteProfile {
    /// One height on the route, and what the route's own climb count had
    /// reached there, the run in progress included.
    struct ClimbMark: Sendable {
        let distanceMeters: Double
        let gainMeters: Double
        let lossMeters: Double

        init(distanceMeters: Double, accumulated: ElevationAccumulator) {
            self.distanceMeters = distanceMeters
            gainMeters = accumulated.gainMeters
            lossMeters = accumulated.lossMeters
        }
    }
}
