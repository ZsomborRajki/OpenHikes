//
//  SeededWalkFixture.swift
//  OpenHikes
//
//  Walks nobody walked, behind `--ui-test-seed-walks=<name>`, written through
//  the real store. `DEBUG` only.
//
//  - `HalfLoop`: half the route, ended by the hiker.
//  - `FullLoop`: the whole route, finished.
//  - `NearTheEnd`: still under way, with the rest of the route one fix away.
//  - `LeftTrail`: still under way, with its hiker off the trail and being
//    asked about it: see ``OffTrailQuestion``.
//  - `LeftTrailUnreadable`: the same, with a line no read of it can fetch.
//

import Foundation
import OpenHikesData
import SwiftData

#if DEBUG
nonisolated enum SeededWalkFixture {
    private struct Walk {
        let name: String
        let fraction: Double
        let activeSeconds: TimeInterval
        let daysAgo: Int
        let hour: Int
        let minute: Int
        /// The two walks stopped for different reasons: a 100% walk labeled
        /// *Ended* is a row the app would never write.
        let endReason: TrailWalkEndReason
    }

    private static let halfLoop = Walk(
        name: "HalfLoop",
        fraction: 0.5,
        activeSeconds: 45 * 60,
        daysAgo: 3,
        hour: 10,
        minute: 15,
        endReason: .ended
    )

    private static let fullLoop = Walk(
        name: "FullLoop",
        fraction: 1.0,
        activeSeconds: 3 * 3600 + 50 * 60,
        // More recent than ``halfLoop``, so it stands at the top of the list.
        daysAgo: 1,
        hour: 8,
        minute: 40,
        // The only reason that reads *Completed*, which a screenshot's caption
        // relies on.
        endReason: .reachedEnd
    )

    private static let all = [halfLoop, fullLoop]

    private static let leftTrailName = "LeftTrail"
    private static let unreadableLineName = "LeftTrailUnreadable"
    private static let leftTrailFraction = 0.4
    private static let nearTheEndName = "NearTheEnd"
    /// Past ``TrailWalkPolicy/reachedEndFraction``, on a route long enough to
    /// leave more than ``TrailWalkPolicy/reachedEndProximityMeters``.
    private static let nearTheEndFraction = 0.97
    /// Seconds since it set off, and since it was last on the trail: a walker's
    /// pace, and long enough off the trail to have been asked.
    private static let leftTrailStartedSecondsAgo: TimeInterval = 3300
    private static let leftTrailSecondsAgo: TimeInterval = 180

    /// Attaches every walk `names` asks for, as a comma-separated list. Unknown
    /// names are skipped.
    @MainActor
    static func attach(named names: String, to hike: Hike, in context: ModelContext, session: TrailWalkSession) {
        for name in names.split(separator: ",") {
            if name == leftTrailName {
                leaveUnderWay(along: hike, covering: leftTrailFraction, in: context, session: session)
                session.askAboutLeavingTrail()
            } else if name == unreadableLineName {
                session.lineLooks.fetch = { _, _ in throw CocoaError(.fileReadUnknown) }
                leaveUnderWay(along: hike, covering: leftTrailFraction, in: context, session: session)
                session.askAboutLeavingTrail()
            } else if name == nearTheEndName {
                leaveUnderWay(along: hike, covering: nearTheEndFraction, in: context, session: session)
            } else {
                attach(one: String(name), to: hike, in: context)
            }
        }
    }

    /// Leaves a walk under way along the first part of `hike`. Adopted by the
    /// session's own launch restore, which a UI-testing launch otherwise skips.
    @MainActor
    private static func leaveUnderWay(
        along hike: Hike,
        covering fraction: Double,
        in context: ModelContext,
        session: TrailWalkSession
    ) {
        guard hike.isAttached else { return }
        let route = hike.route
        let routeDistance = RouteProfile(route: route).totalDistanceMeters
        let covered = routeDistance * fraction
        guard covered > 0 else { return }
        let now = Date.now
        var walk = TrailWalkRecord(
            hikeID: hike.id,
            routeDistanceMeters: routeDistance,
            startedAt: now.addingTimeInterval(-leftTrailStartedSecondsAgo),
            routeRevision: TrailWalkRecord.routeRevision(of: route)
        )
        // Inside what a walk bridges.
        for distance in stride(from: 0, to: covered, by: TrailWalkPolicy.minimumCoverageMeters) {
            walk.coverage.record(distance: distance)
        }
        walk.coverage.record(distance: covered)
        walk.lastFollowedDistanceMeters = covered
        walk.lastMatchedAt = now.addingTimeInterval(-leftTrailSecondsAgo)
        hike.walkInProgress = walk
        try? context.save()
        session.restoreAtLaunch(now: now)
    }

    /// A wall-clock morning `daysAgo` days back, so no launch hour gives a walk
    /// that finishes after midnight.
    private static func morning(daysAgo: Int, hour: Int, minute: Int) -> Date {
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: .now)
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: midnight) ?? midnight
        return calendar.date(
            bySettingHour: hour, minute: minute, second: 0, of: day
        ) ?? day
    }

    @MainActor
    private static func attach(one name: String, to hike: Hike, in context: ModelContext) {
        guard let fixture = all.first(where: { $0.name == name }),
              hike.isAttached else { return }
        let routeDistance = hike.distanceMeters
        let covered = routeDistance * fixture.fraction
        let startedAt = Self.morning(
            daysAgo: fixture.daysAgo,
            hour: fixture.hour,
            minute: fixture.minute
        )
        let walk = HikeWalk(
            hikeID: hike.id,
            startedAt: startedAt,
            endedAt: startedAt.addingTimeInterval(fixture.activeSeconds),
            activeSeconds: fixture.activeSeconds,
            coveredIntervals: [0, covered],
            furthestDistanceMeters: covered,
            routeDistanceMeters: routeDistance,
            endReason: fixture.endReason,
            routeRevision: TrailWalkRecord.routeRevision(of: hike.route)
        )
        context.insert(walk)
        walk.hike = hike
        try? context.save()
    }
}
#endif
