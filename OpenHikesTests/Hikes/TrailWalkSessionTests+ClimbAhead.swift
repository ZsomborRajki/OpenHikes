//
//  TrailWalkSessionTests+ClimbAhead.swift
//  OpenHikesTests
//
//  The climb still ahead of a walk, as the session hands it to the widget:
//  the figure the time left is worked out from, so the two cannot describe
//  two different ways ahead.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import Testing

extension TrailWalkSessionTests {
    /// Ten kilometres that rise 200 m and then another 1000 m.
    private func summitHike() -> Hike {
        Fixture.hike(in: context, title: "Summit Path", route: WalkTimeLeftDirectionTests.route)
    }

    @Test("a walk's payload carries what is still to climb")
    func payloadCarriesTheClimbAhead() throws {
        let session = session()
        let walked = summitHike()
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 0, through: 40)

        // Halfway up the gentle part: 100 m of it left, then the 1000 m.
        let ahead = try #require(session.ascentLeftMeters())
        #expect(ahead.isApproximatelyEqual(to: 1100, absoluteTolerance: 1))
        #expect(session.payload(for: walked.id)?.ascentLeftMeters == ahead)
    }

    /// A walk heading back down has the route's descents ahead of it as its
    /// climb, and this route has none.
    @Test("a walk that turned back has only the way back left to climb")
    func aTurnedWalkClimbsTheWayBack() throws {
        let session = session()
        let walked = summitHike()
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 0, through: 80)
        walk(session, hike: walked, profile: profile, from: 79, through: 65)
        #expect(try #require(session.record).coverage.direction == .towardsStart)

        let ahead = try #require(session.ascentLeftMeters())
        #expect(ahead.isApproximatelyEqual(to: 0, absoluteTolerance: 0.001))
        #expect(session.payload(for: walked.id)?.ascentLeftMeters == ahead)
    }

    @Test("no walk, or no match yet, has no climb ahead to state")
    func noMatchNoClimbAhead() {
        let session = session()
        #expect(session.ascentLeftMeters() == nil)

        let walked = summitHike()
        #expect(session.start(hike: walked, profile: RouteProfile(route: walked.route)))
        #expect(session.ascentLeftMeters() == nil)
        #expect(session.payload(for: walked.id)?.ascentLeftMeters == nil)
    }

    @Test("a route with no heights has no climb ahead")
    func noHeightsNoClimbAhead() {
        let session = session()
        let level = WalkTimeLeftDirectionTests.route.map { point in
            RouteCoordinate(latitude: point.latitude, longitude: point.longitude)
        }
        let walked = Fixture.hike(in: context, title: "Towpath", route: level)
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 0, through: 40)

        #expect(session.payload(for: walked.id) != nil)
        #expect(session.ascentLeftMeters() == nil)
        #expect(session.payload(for: walked.id)?.ascentLeftMeters == nil)
    }
}
