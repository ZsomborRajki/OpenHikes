//
//  PendingWalkStart.swift
//  OpenHikes
//
//  A walk a matched fix has proposed and movement has not yet confirmed.
//
//  A match says where the hiker is, not that they are walking: a trail can
//  pass the front door. So the first match proposes, and the walk starts once
//  the hiker has moved ``confirmingMeters`` along the route in more than one
//  fix, dated from when they set off. A proposal is never published,
//  persisted or drawn.
//

import Foundation
import OpenHikesData

struct PendingWalkStart: Equatable {
    /// The minimum a walk needs to be kept, so a walk that starts is never one
    /// an End would throw away.
    static let confirmingMeters = TrailWalkPolicy.minimumCoverageMeters
    /// How close to the first match another still counts as not having set off.
    static let stillRadiusMeters = confirmingMeters / 2
    /// How many matches, each further out than the last, setting off is seen
    /// in.
    static let confirmingSteps = 2
    /// How long a proposal waits for its next match before it is forgotten.
    static let expiresAfter: TimeInterval = 30 * 60

    /// The walk as it would stand if it started now, minus its date.
    private(set) var record: TrailWalkRecord
    /// Where along the route the first match put the hiker.
    private let originMeters: Double
    /// How far apart the route's two ends are, when the first match was within
    /// ``stillRadiusMeters`` of one of them, and `nil` anywhere else.
    private let gapThroughEndsMeters: Double?
    /// When the last match near the first one landed, which dates a confirmed
    /// walk.
    private var setOffAt: Date
    /// The matches read straight along the route.
    private var straightAlong = Departure()
    /// The matches read the shorter way: straight along, or, from a trailhead
    /// both of the route's ends share, round through the ends. A hiker who sets
    /// off round a loop against its stored direction is matched near its far
    /// end, and read straight along comes nearer with every step.
    ///
    /// Beside the straight reading rather than instead of it: past halfway
    /// round, a route that comes back through its trailhead confirms only
    /// straight along. And the shorter way, not the way round, or a phone that
    /// snaps along the trail and drifts back reads as stepping out.
    private var shorterWay = Departure()

    /// - Parameter endsApartMeters: see ``endsApartMeters(of:)``.
    init(
        hikeID: UUID,
        routeDistanceMeters: Double,
        endsApartMeters: Double,
        routeRevision: String?,
        distance: Double,
        at date: Date
    ) {
        record = TrailWalkRecord(
            hikeID: hikeID,
            routeDistanceMeters: routeDistanceMeters,
            startedAt: date,
            routeRevision: routeRevision
        )
        originMeters = distance
        let fromNearerEnd = min(distance, routeDistanceMeters - distance)
        gapThroughEndsMeters = fromNearerEnd <= Self.stillRadiusMeters ? endsApartMeters : nil
        setOffAt = date
        record.coverage.record(distance: distance)
        record.lastFollowedDistanceMeters = distance
    }

    /// How far apart `profile`'s two ends are on the ground: nothing on a loop
    /// or an out-and-back.
    static func endsApartMeters(of profile: RouteProfile) -> Double {
        guard let start = profile.coordinate(atDistance: 0),
              let end = profile.coordinate(atDistance: profile.totalDistanceMeters)
        else { return .infinity }
        return RouteGeometry.distanceMeters(from: start, to: end)
    }

    var hikeID: UUID { record.hikeID }

    mutating func record(distance: Double, at date: Date) {
        // Out of order says nothing new.
        guard date >= record.lastActivityAt else { return }
        record.coverage.record(distance: distance)
        record.lastMatchedAt = date
        record.lastFollowedDistanceMeters = distance
        let along = abs(distance - originMeters)
        let shorter = gapThroughEndsMeters.map { min(along, record.routeDistanceMeters - along + $0) } ?? along
        // Still, read either way: a hiker at a loop's trailhead is matched
        // either side of the join. On a loop under about 150 m they never get
        // far enough from it, so only Start begins a walk there.
        if shorter <= Self.stillRadiusMeters {
            setOffAt = date
            straightAlong = Departure()
            shorterWay = Departure()
        } else {
            straightAlong.record(along)
            shorterWay.record(shorter)
        }
    }

    /// Whether the hiker has walked far enough along the route, with the
    /// stretch between covered rather than bridged by a jump the coverage
    /// refused.
    var isConfirmed: Bool {
        (straightAlong.isConfirmed || shorterWay.isConfirmed) && record.coverage.meetsMinimum
    }

    func isExpired(at now: Date) -> Bool {
        now.timeIntervalSince(record.lastActivityAt) > Self.expiresAfter
    }

    var confirmedRecord: TrailWalkRecord {
        var walk = record
        walk.startedAt = setOffAt
        walk.phaseChangedAt = setOffAt
        return walk
    }

    /// How far out one reading of the matches has seen the hiker go since they
    /// set off.
    private struct Departure: Equatable {
        /// The furthest a match has landed from the origin.
        private(set) var meters: Double = 0
        /// How many matches have each landed further from the origin than any
        /// before them. A snapped phone puts one match a few hundred meters
        /// along and then repeats it.
        private(set) var steps = 0

        var isConfirmed: Bool {
            meters >= PendingWalkStart.confirmingMeters && steps >= PendingWalkStart.confirmingSteps
        }

        mutating func record(_ fromOrigin: Double) {
            guard fromOrigin > meters else { return }
            meters = fromOrigin
            steps += 1
        }
    }
}
