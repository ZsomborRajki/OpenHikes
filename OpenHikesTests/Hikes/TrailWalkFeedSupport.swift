//
//  TrailWalkFeedSupport.swift
//  OpenHikesTests
//
//  The session's feeds and Start as most suites call them: with a fix that
//  says nothing of its accuracy, which leaves a turn at
//  `TrailWalkPolicy.minimumTurnMeters`, and along the line the hike has as
//  the call is made, named by the function the app names it by. The app's own
//  entry points take no default, so the compiler holds each feed to handing
//  over the fix's real accuracy (#1307) and the line it was matched against;
//  a suite about either names one.
//

import Foundation
@testable import OpenHikes
import OpenHikesData

extension TrailWalkSession {
    /// ``recordForegroundMatch(hike:profile:distance:accuracy:revision:at:)``
    /// for a fix that reports no uncertainty, taken now, along the hike's own
    /// line.
    @discardableResult func recordForegroundMatch(
        hike: Hike,
        profile: RouteProfile,
        distance: Double,
        accuracy: Double = 0,
        revision: String? = nil,
        at timestamp: Date? = nil
    ) -> Bool {
        let line: String = revision ?? TrailWalkRecord.routeRevision(of: hike.route)
        let takenAt: Date = timestamp ?? clock()
        return recordForegroundMatch(
            hike: hike,
            profile: profile,
            distance: distance,
            accuracy: accuracy,
            revision: line,
            at: takenAt
        )
    }

    /// ``recordBackgroundMatch(hikeID:distance:accuracy:at:revision:)`` for a
    /// fix that reports no uncertainty, along the hike's own line.
    @discardableResult func recordBackgroundMatch(
        hike: Hike,
        distance: Double,
        at timestamp: Date,
        revision: String? = nil
    ) -> Bool {
        recordBackgroundMatch(
            hikeID: hike.id,
            distance: distance,
            accuracy: 0,
            at: timestamp,
            revision: revision ?? TrailWalkRecord.routeRevision(of: hike.route)
        )
    }

    /// ``start(hike:profile:revision:)`` along the hike's own line.
    @discardableResult func start(hike: Hike, profile: RouteProfile) -> Bool {
        start(hike: hike, profile: profile, revision: TrailWalkRecord.routeRevision(of: hike.route))
    }
}
