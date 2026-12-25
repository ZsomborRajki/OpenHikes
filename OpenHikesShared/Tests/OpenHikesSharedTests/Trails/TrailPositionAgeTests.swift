//
//  TrailPositionAgeTests.swift
//  OpenHikesSharedTests
//
//  What a followed trail's payload still says once nobody has said for half an
//  hour where the hiker is.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Trail position age")
struct TrailPositionAgeTests {
    private static let taken = Date(timeIntervalSince1970: 1_700_000_000)
    private static let expiry = taken.addingTimeInterval(30 * 60)

    private static func walk(_ state: SharedTrailSnapshot.Walk.State) -> SharedTrailSnapshot.Walk {
        SharedTrailSnapshot.Walk(
            state: state,
            coveredFraction: 0.4,
            furthestDistanceMeters: 4000,
            activeSeconds: 3600,
            startedAt: taken.addingTimeInterval(-3600),
            secondsLeft: 5400,
            metersLeft: 6000,
            ascentLeftMeters: 410,
            direction: .towardsEnd
        )
    }

    /// Written ten minutes after its fix, as a pause or a resume writes it.
    private static func snapshot(
        fix: Bool = true,
        walk: SharedTrailSnapshot.Walk? = nil
    ) -> SharedTrailSnapshot {
        SharedTrailSnapshot(
            hikeID: UUID(),
            title: "Ridge Loop",
            tintHex: "#34C759FF",
            totalDistanceMeters: 10_000,
            polyline: [.init(latitude: 47.63, longitude: 12.86), .init(latitude: 47.64, longitude: 12.87)],
            elevationLowMeters: 600,
            elevationHighMeters: 1014,
            liveFix: fix ? .init(
                coordinate: .init(latitude: 47.635, longitude: 12.865),
                distanceAlongRouteMeters: 4000,
                offRouteMeters: 5,
                timestamp: taken,
                elevationMeters: 742
            ) : nil,
            walk: walk,
            updatedAt: taken.addingTimeInterval(600)
        )
    }

    @Test("a position holds for half an hour from its fix, however late the payload was written")
    func positionIsAsOldAsItsFix() {
        let followed = Self.snapshot()
        #expect(followed.positionExpiresAt == Self.expiry)
        #expect(followed.droppingOldPosition(at: Self.expiry.addingTimeInterval(-1)) == followed)
        #expect(followed.droppingOldPosition(at: Self.expiry).liveFix == nil)
    }

    @Test("a trail whose position is too old is the trail with nobody on it")
    func plainFollowBecomesTheTrail() {
        let followed = Self.snapshot()
        var trail = followed
        trail.liveFix = nil

        let later = followed.droppingOldPosition(at: Self.expiry)

        #expect(later == trail)
        #expect(!later.isUnderWay)
        #expect(later.wayBehind == nil)
        #expect(later.progressFraction == nil)
        #expect(later.remainingDistanceMeters == nil)
        #expect(later.positionExpiresAt == nil, "there is nothing more to take back")
    }

    @Test("a walk under way keeps what it has covered, and gives up what was ahead of the old position")
    func activeWalkKeepsItsCoverage() {
        let walked = Self.snapshot(walk: Self.walk(.active))

        let later = walked.droppingOldPosition(at: Self.expiry)

        #expect(later.progressFraction == 0.4)
        #expect(later.coveredMeters == 4000)
        #expect(later.walk?.activeSeconds == 3600)
        #expect(later.wayBehind == nil)
        #expect(later.remainingDistanceMeters == nil)
        #expect(later.secondsLeft(asOf: Self.expiry) == nil)
        #expect(later.arrival == nil)
        #expect(!later.knowsWayAhead)
        #expect(later.statsGrid().map(\.kind) == [.highPoint, .lowPoint, .elapsed, .distance])
        #expect(later.positionExpiresAt == nil)
    }

    @Test("a paused walk gives up the hiker's place and keeps every figure")
    func pausedWalkKeepsItsFigures() {
        let paused = Self.snapshot(walk: Self.walk(.paused))

        let later = paused.droppingOldPosition(at: Self.expiry)

        #expect(later.liveFix == nil)
        #expect(later.wayBehind == nil)
        #expect(later.walk == paused.walk)
        #expect(later.progressFraction == paused.progressFraction)
        #expect(later.remainingDistanceMeters == 6000)
        #expect(later.secondsLeft(asOf: Self.expiry) == 5400)
        #expect(later.positionExpiresAt == nil)
    }

    @Test("off the trail, what a walk says of the way ahead is as old as its last match")
    func offTheTrailTheEstimateAgesToo() {
        var walked = Self.snapshot(fix: false, walk: Self.walk(.active))
        #expect(
            walked.positionExpiresAt == walked.updatedAt.addingTimeInterval(30 * 60),
            "an older writer does not say when that was"
        )
        walked.walk?.matchedAt = Self.taken
        #expect(walked.positionExpiresAt == Self.expiry)
        #expect(!walked.droppingOldPosition(at: Self.expiry).knowsWayAhead)
        #expect(Self.snapshot(fix: false, walk: Self.walk(.paused)).positionExpiresAt == nil)
        #expect(Self.snapshot(fix: false).positionExpiresAt == nil)
    }
}
