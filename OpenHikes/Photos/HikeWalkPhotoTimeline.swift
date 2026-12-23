//
//  HikeWalkPhotoTimeline.swift
//  OpenHikes
//
//  Where the hiker had got to during a *walk* along a trail whose own route has
//  somebody else's clock or none, such as an imported one.
//
//  A ``HikeWalk`` says when it started and ended and which stretches of the
//  route it covered. That is a window and a union of stretches, not a clock, so
//  this answers with even progress through the union. Two limits bound what
//  that is worth:
//
//  - The union has no walking order. A walk that went one way throughout is
//    placed the way it went, down from the top when it set out from the route's
//    stored end. A walk with stretches both ways is placed in the order the
//    route is written in, which is a guess.
//  - Progress is even in wall-clock time. A walk records how long it was
//    stopped and not *when*, so a photograph taken after a long pause is placed
//    further along than the hiker had got.
//
//  So a photo placed this way carries ``PhotoMatchEvidence/walk``, and the
//  review grid says so.
//

import Foundation
import OpenHikesData

nonisolated struct HikeWalkPhotoTimeline: Equatable, Sendable {
    /// How far off the covered union a photograph's own position may be and
    /// still be part of this walk. The union ends where a *match* landed, and
    /// matches come only as often as location wakes the app, so the ground just
    /// past an end is routinely walked and not covered. The same slack
    /// ``LibraryPhotoMatcher/maximumOffRouteMeters`` allows across the route,
    /// applied along it.
    static let coverageSlackMeters: Double = 100

    let startedAt: Date
    let endedAt: Date
    /// The covered union in meters along the route, ascending and merged —
    /// ``TrailWalkCoverage/ranges``.
    let ranges: [ClosedRange<Double>]
    /// The union's total length, which the walk's clock is spread over.
    let coveredMeters: Double
    /// Whether every stretch of the walk went back towards the route's stored
    /// start, so progress runs down through ``ranges`` from the top.
    /// ``TrailWalkCoverage/walkedTowardsStart`` leaves out a match that landed
    /// a step behind the one before it, so an odd step back does not make it a
    /// walk both ways.
    let walkedTowardsStart: Bool

    /// `nil` for a walk that covered nothing, or whose stored clock runs
    /// backwards: neither can place anything, and its window would only widen
    /// the fetch.
    init?(startedAt: Date, endedAt: Date, coverage: TrailWalkCoverage) {
        let walked = coverage.ranges.filter { $0.upperBound > $0.lowerBound }
        guard !walked.isEmpty, endedAt >= startedAt else { return nil }
        self.startedAt = startedAt
        self.endedAt = endedAt
        ranges = walked
        coveredMeters = walked.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
        walkedTowardsStart = coverage.walkedTowardsEnd.isEmpty && !coverage.walkedTowardsStart.isEmpty
    }

    /// Every moment a photograph of this walk could carry, with the grace a
    /// recorded route is given at both ends.
    var searchWindow: ClosedRange<Date> {
        let earliest = startedAt.addingTimeInterval(-HikePhotoTimeline.graceInterval)
        let latest = endedAt.addingTimeInterval(HikePhotoTimeline.graceInterval)
        return earliest...latest
    }

    /// How far along the route the walk had got at `date`. `nil` only outside
    /// ``searchWindow``; within the grace at either end it is the walk's end
    /// nearest it.
    func distanceAlongRoute(at date: Date) -> Double? {
        guard searchWindow.contains(date) else { return nil }
        let span = endedAt.timeIntervalSince(startedAt)
        // A walk stored with one instant for both ends has no fraction to take,
        // and offers its start.
        let fraction = span > 0 ? min(max(0, date.timeIntervalSince(startedAt)), span) / span : 0
        let walkedMeters = coveredMeters * fraction
        // Walked down from the top, a distance into the walk is the same
        // distance short of the union's top.
        var remaining = walkedTowardsStart ? coveredMeters - walkedMeters : walkedMeters
        for range in ranges {
            let length = range.upperBound - range.lowerBound
            if remaining <= length { return range.lowerBound + remaining }
            remaining -= length
        }
        // Only reachable through floating-point drift across the sum above.
        return ranges[ranges.count - 1].upperBound
    }

    /// Whether a point this far along the route is part of what this walk
    /// covered, within ``coverageSlackMeters``. A photograph taken at the far
    /// end of a trail while the hiker walked only its first kilometer is not
    /// one of the walk.
    func covers(_ distanceAlongRoute: Double) -> Bool {
        ranges.contains { range in
            distanceAlongRoute >= range.lowerBound - Self.coverageSlackMeters
                && distanceAlongRoute <= range.upperBound + Self.coverageSlackMeters
        }
    }
}

extension Hike {
    /// This hike's finished walks as photo timelines, oldest first: the walks
    /// along the line the hike has now, and no others.
    ///
    /// A walk's stretches are meters along the route as it stood when the walk
    /// ended, and after an edit the same distances name other ground. So a walk
    /// along another line, or one that records no line, is left out whole — see
    /// ``HikeWalk/isAlong(revision:)``.
    ///
    /// Two walks that started at the same instant go in id order, because the
    /// relationship promises none and ``HikePhotoSearchPlan/Fingerprint`` has
    /// to read as itself from any context.
    ///
    /// `nonisolated`, because a photo search reads it off the main actor — see
    /// ``HikePhotoSearchPlan/SourceRead``.
    nonisolated var walkPhotoTimelines: [HikeWalkPhotoTimeline] {
        walksAlongCurrentRoute
            .sorted { lhs, rhs in
                lhs.startedAt != rhs.startedAt
                    ? lhs.startedAt < rhs.startedAt
                    : lhs.id.uuidString < rhs.id.uuidString
            }
            .compactMap(Self.photoTimeline(of:))
    }

    /// Whether ``walkPhotoTimelines`` would hold anything along `route`, the
    /// line the hike has now as its screen read it, without building every
    /// timeline.
    func hasWalkPhotoTimeline(along route: [RouteCoordinate]) -> Bool {
        finishedWalks(along: route).contains { Self.photoTimeline(of: $0) != nil }
    }

    /// The finished walks along the line the hike has now.
    nonisolated private var walksAlongCurrentRoute: [HikeWalk] {
        finishedWalks(along: route)
    }

    /// The finished walks along `route`. Read lazily: the revision reads every
    /// point of the line, and a hike with no walks never pays for it.
    nonisolated private func finishedWalks(along route: @autoclosure () -> [RouteCoordinate]) -> [HikeWalk] {
        let finished = walks ?? []
        guard !finished.isEmpty else { return [] }
        let revision = TrailWalkRecord.routeRevision(of: route())
        return finished.filter { $0.isAlong(revision: revision) }
    }

    nonisolated private static func photoTimeline(of walk: HikeWalk) -> HikeWalkPhotoTimeline? {
        HikeWalkPhotoTimeline(
            startedAt: walk.startedAt,
            endedAt: walk.endedAt,
            coverage: walk.coverage
        )
    }
}
