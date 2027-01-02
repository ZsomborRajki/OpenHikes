//
//  HikeWorkoutPauses.swift
//  OpenHikes
//
//  When a finished walk was not walking, in the shape Health wants it.
//
//  The workout keeps the wall clock, and its pauses say what did not count,
//  because `HKWorkoutBuilder.elapsedTime(at:)` leaves them out. A workout cut
//  short instead would end before its route does.
//
//  The pauses are the route's, not the journal's, whose `pausedIntervals` is
//  incomplete. So the duration comes to the one the hike shows, which is also
//  added up from the gaps between its points.
//

import Algorithms
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated enum HikeWorkoutPauses {
    /// When the hiker stopped, or the route's last point if that is later or no
    /// stop was written, so that no point falls outside the workout.
    ///
    /// A stop too late for ``HealthKitWorkoutWriter/longestWorkout`` gives way
    /// to the last point, which leaves out only the pause after it.
    static func end(
        stoppedAt: Date?,
        startedAt: Date,
        route: [RouteCoordinate]
    ) -> Date {
        let lastPoint = route.last { $0.timestamp != nil }?.timestamp
        let end = [stoppedAt, lastPoint, startedAt].compacted().max() ?? startedAt
        guard let lastPoint, end.timeIntervalSince(startedAt) > HealthKitWorkoutWriter.longestWorkout else {
            return end
        }
        return max(lastPoint, startedAt)
    }

    /// The stretches between `start` and `end` the route was not recording:
    /// before its first point, across every ``RouteBoundary/paused`` leg, and
    /// after its last point, where a walk stopped while paused shows up.
    ///
    /// Empty for a route with no timestamps, which says nothing about when the
    /// walk stood still.
    static func pauses(
        in route: [RouteCoordinate],
        from start: Date,
        to end: Date
    ) -> [DateInterval] {
        guard end > start else { return [] }
        let segments = activeSegments(of: route)
        guard !segments.isEmpty else { return [] }
        var pauses: [DateInterval] = []
        var cursor = start
        for segment in segments {
            let from = max(segment.start, start)
            let to = min(segment.end, end)
            guard to > from else { continue }
            if from > cursor {
                pauses.append(DateInterval(start: cursor, end: from))
            }
            cursor = max(cursor, to)
        }
        if end > cursor {
            pauses.append(DateInterval(start: cursor, end: end))
        }
        return pauses
    }

    /// Each piece of the route cut at its pauses (``TrailRuns/pieces``), from
    /// its first timestamp to its latest. Cut before points with no timestamp
    /// are passed over, or a pause that lands on one would be lost with it.
    private static func activeSegments(of route: [RouteCoordinate]) -> [DateInterval] {
        route.trailRuns.pieces.compactMap { piece in
            let times = route[piece].compactMap(\.timestamp)
            guard let first = times.first, let latest = times.max() else { return nil }
            return DateInterval(start: first, end: latest)
        }
    }
}
