//
//  TrailWalkSession+TimeLeft.swift
//  OpenHikes
//
//  How far and how long the walk under way has left: ``WalkTimeLeft`` has the
//  estimate.
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated struct WalkTimeLeftMark: Sendable {
    /// So the map draws the mark only over this hike's line.
    let hikeID: UUID
    /// Halfway along the way ahead, on the walked line.
    let coordinate: CLLocationCoordinate2D
    let seconds: TimeInterval
}

extension TrailWalkSession {
    /// Seconds left at `now`, over ``metersLeft``, or `nil` with nothing honest
    /// to say. Not observable: the leaves that draw it are redrawn by every
    /// matched fix, through ``metersLeft``.
    func secondsLeft(at now: Date) -> TimeInterval? {
        guard let record, let walkedProfile,
              let position = record.lastFollowedDistanceMeters else { return nil }
        return WalkTimeLeft.seconds(
            profile: walkedProfile,
            position: position,
            coverage: record.coverage,
            activeSeconds: record.activeSeconds(at: now)
        )
    }

    /// The climb ``secondsLeft(at:)`` times. `nil` with no walk, before a first
    /// match, and with no heights on the way ahead.
    func ascentLeftMeters() -> Double? {
        guard let record, let walkedProfile,
              let position = record.lastFollowedDistanceMeters else { return nil }
        return WalkTimeLeft.climbAhead(
            profile: walkedProfile,
            position: position,
            coverage: record.coverage
        )?.gainMeters
    }

    /// Which end ``metersLeft`` is measured to. `nil` with no walk, and before
    /// a first match. A guess until ``TrailWalkCoverage/direction`` can say, so
    /// not for junction warnings, which wait to be told.
    func directionAhead() -> RouteTravelDirection? {
        guard let record, let position = record.lastFollowedDistanceMeters else { return nil }
        return WalkTimeLeft.isGoingToStart(
            position: position,
            coverage: record.coverage,
            routeMeters: record.routeDistanceMeters
        ) ? .towardsStart : .towardsEnd
    }

    /// A live walk's payload with the way ahead on it. Not inside the payload's
    /// builder, because a walk that has just ended is built there too.
    func withWayAhead(_ walk: SharedTrailSnapshot.Walk) -> SharedTrailSnapshot.Walk {
        var walk = walk
        walk.ascentLeftMeters = ascentLeftMeters()
        walk.direction = directionAhead()
        return walk
    }

    /// `nil` whenever there is no time left to say.
    func timeLeftMark() -> WalkTimeLeftMark? {
        guard let walkedHikeID, let record, let walkedProfile,
              let position = record.lastFollowedDistanceMeters,
              let seconds = secondsLeft() else { return nil }
        let midway = WalkTimeLeft.midwayAhead(
            position: position,
            coverage: record.coverage,
            routeMeters: walkedProfile.totalDistanceMeters
        )
        guard let coordinate = walkedProfile.coordinate(atDistance: midway) else { return nil }
        return WalkTimeLeftMark(hikeID: walkedHikeID, coordinate: coordinate, seconds: seconds)
    }

    /// From where the hiker last matched to the end the walk is going for, or
    /// the whole route before a first match.
    static func metersLeft(of walk: TrailWalkRecord) -> Double {
        guard let position = walk.lastFollowedDistanceMeters else { return walk.routeDistanceMeters }
        return WalkTimeLeft.metersAhead(
            position: position,
            coverage: walk.coverage,
            routeMeters: walk.routeDistanceMeters
        )
    }

    /// Tells the reminders when this walk now looks like ending, for
    /// ``DuskWatch``.
    func estimateFinish(at now: Date) {
        guard let reminders, let hikeID = walkedHikeID, let walkedHike,
              let left = secondsLeft(at: now) else { return }
        let position = record?.lastFollowedDistanceMeters.flatMap { walkedProfile?.coordinate(atDistance: $0) }
        reminders.walkFinishEstimated(
            finishAt: now.addingTimeInterval(left),
            civilDusk: daylight(hikeID, position, now)?.civilDusk,
            trailTitle: Self.bannerName(of: walkedHike),
            at: now
        )
    }
}
