//
//  TrailWalkFeedSupport.swift
//  OpenHikesTests
//
//  The session's feeds and Start as most suites call them: with a fix that
//  says nothing of its accuracy, which leaves a turn at
//  `TrailWalkPolicy.minimumTurnMeters`, and along the line the hike has as the
//  call is made.
//
//  The app's own entry points take no default, so that the compiler holds each
//  feed to handing over the fix's real accuracy and the line it was matched
//  against. A suite about either names one.
//

import Foundation
@testable import OpenHikes
import OpenHikesData

extension TrailWalkSession {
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

    @discardableResult func start(hike: Hike, profile: RouteProfile) -> Bool {
        start(hike: hike, profile: profile, revision: TrailWalkRecord.routeRevision(of: hike.route))
    }
}
