//
//  HikeWalk.swift
//  OpenHikesData
//
//  One finished walk along a hike: when it was walked, for how long, and how
//  much of the route it covered.
//
//  A `@Model` rather than a value array on `Hike`, so that a write to the
//  hike does not invalidate the history's `@Query`, and so that the
//  relationship's cascade takes the walks with the hike.
//
//  The mirrored CloudKit schema never lets a column change type or go away,
//  which is why `endReasonID` is a string and `coveredIntervals` a flat
//  `[Double]`.
//

import Foundation
import SwiftData

@Model
public final class HikeWalk {
    /// `#Index` rather than `#Unique`: mirroring forbids a uniqueness
    /// constraint.
    #Index<HikeWalk>([\.id], [\.hikeID], [\.startedAt])

    // Every non-optional column carries an inline default, because mirroring
    // refuses to open a store whose mandatory attributes cannot be backfilled.

    public var id = UUID()
    /// The host's id, by value, for the queries to filter on.
    public var hikeID = UUID()
    /// The host. Optional and inversed, both required by CloudKit mirroring.
    public var hike: Hike?
    public var startedAt = Date.distantPast
    /// A real value on every row: a walk under way is not a row but
    /// `HikeLocalState.walkInProgress`.
    public var endedAt = Date.distantPast
    /// The clock minus pauses.
    public var activeSeconds: Double = 0
    /// ``TrailWalkCoverage/intervals`` as the walk closed. Read through
    /// ``coverage``: a pair's order is which way the hiker went.
    public var coveredIntervals: [Double] = []
    public var furthestDistanceMeters: Double = 0
    /// The route's length at the time of the walk: a later edit must not
    /// rewrite history.
    public var routeDistanceMeters: Double = 0
    /// ``TrailWalkEndReason`` by raw value.
    public var endReasonID: String = TrailWalkEndReason.ended.rawValue
    /// Which line the walk was along: ``TrailWalkRecord/routeRevision`` as the
    /// walk closed. The length cannot say it: a reversed route keeps it and
    /// moves every meter. A walk that names no line is along none.
    public var routeRevision: String?

    public init(
        hikeID: UUID,
        startedAt: Date,
        endedAt: Date,
        activeSeconds: Double,
        coveredIntervals: [Double],
        furthestDistanceMeters: Double,
        routeDistanceMeters: Double,
        endReason: TrailWalkEndReason,
        routeRevision: String? = nil,
        id: UUID = UUID()
    ) {
        self.id = id
        self.hikeID = hikeID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.activeSeconds = activeSeconds
        self.coveredIntervals = coveredIntervals
        self.furthestDistanceMeters = furthestDistanceMeters
        self.routeDistanceMeters = routeDistanceMeters
        endReasonID = endReason.rawValue
        self.routeRevision = routeRevision
    }
}

public extension HikeWalk {
    /// `nil` for a value this build does not know.
    var endReason: TrailWalkEndReason? { TrailWalkEndReason(rawValue: endReasonID) }

    var coverage: TrailWalkCoverage {
        TrailWalkCoverage(intervals: coveredIntervals, furthestDistanceMeters: furthestDistanceMeters)
    }

    var coveredFraction: Double {
        coverage.fractionComplete(routeDistanceMeters: routeDistanceMeters) ?? 0
    }

    var uncoveredMeters: Double {
        max(0, routeDistanceMeters - coverage.coveredMeters)
    }

    /// Whether the route whose ``TrailWalkRecord/routeRevision(of:)`` is
    /// `revision` is still the line this walk's distances are measured along.
    func isAlong(revision: String) -> Bool {
        routeRevision == revision
    }

    convenience init(closing record: TrailWalkRecord, at endedAt: Date, reason: TrailWalkEndReason) {
        self.init(
            hikeID: record.hikeID,
            startedAt: record.startedAt,
            endedAt: endedAt,
            activeSeconds: record.activeSeconds(at: endedAt),
            coveredIntervals: record.coverage.intervals,
            furthestDistanceMeters: record.coverage.furthestDistanceMeters,
            routeDistanceMeters: record.routeDistanceMeters,
            endReason: reason,
            routeRevision: record.routeRevision
        )
    }
}
