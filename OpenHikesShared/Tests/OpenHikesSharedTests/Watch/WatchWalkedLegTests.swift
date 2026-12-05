//
//  WatchWalkedLegTests.swift
//  OpenHikesSharedTests
//
//  Whether a walk the watch stopped is sent to the phone, when a pause is
//  in it (#1973). A fix, a pause and a fix where the walk resumed is two
//  fixes, and the one leg between them is the pause, which the phone neither
//  measures nor draws: sent, it became a hike of 0 m with no line. What is
//  asked instead is whether a leg was walked —
//  ``TrailRuns/hasWalkedLeg(arrivingAcrossPause:)``, which `TrailRunsTests`
//  holds to the runs a map draws.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Watch walk with a pause in it")
struct WatchWalkedLegTests {
    private static let latitude = 47.55
    private static let longitude = 12.90
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)
    private static let pauseSeconds: TimeInterval = 600

    /// A walk that took one fix, paused, and took `walkedAfter + 1` more a
    /// kilometre north once it resumed, about 11 m apart.
    private static func walk(walkedAfter: Int) -> WatchWalkAccumulator {
        var walk = WatchWalkAccumulator()
        walk.accept(latitude: latitude, longitude: longitude, timestamp: start, horizontalAccuracy: 5)
        walk.pause()
        for step in 0...walkedAfter {
            walk.accept(
                latitude: latitude + 0.01 + Double(step) * 0.0001,
                longitude: longitude,
                timestamp: start.addingTimeInterval(pauseSeconds + Double(step) * 8),
                horizontalAccuracy: 5
            )
        }
        return walk
    }

    private static func sent(_ walk: WatchWalkAccumulator) -> WatchRecordedWalk? {
        walk.recordedWalk(
            sessionID: UUID(),
            startedAt: start,
            endedAt: walk.fixes.last?.timestamp ?? start
        )
    }

    @Test("a recording whose only leg is a pause does not become a hike")
    func aPausedLegIsNotWorthSending() {
        let walk = Self.walk(walkedAfter: 0)

        #expect(walk.fixes.map(\.resumesAfterPause) == [false, true])
        #expect(Self.sent(walk) == nil)
    }

    @Test("a recording with a leg walked after its pause becomes a hike")
    func aLegAfterAPauseIsWorthSending() {
        let walk = Self.walk(walkedAfter: 1)

        #expect(Self.sent(walk)?.fixes.count == 3)
    }

    /// What the phone's import asks of a walk that crossed anyway, from a
    /// build before this rule: the same question, of the fixes as they came.
    @Test(
        "a walk is worth keeping exactly when a leg of it was walked",
        arguments: [
            ([false], false),
            ([false, true], false),
            ([false, true, true], false),
            ([false, false], true),
            ([false, true, false], true),
        ] as [([Bool], Bool)]
    )
    func worthKeepingIsAWalkedLeg(resumes: [Bool], keeps: Bool) {
        let fixes = resumes.map { resumesAfterPause in
            WatchRecordedFix(
                latitude: Self.latitude,
                longitude: Self.longitude,
                timestamp: Self.start,
                horizontalAccuracy: 5,
                resumesAfterPause: resumesAfterPause
            )
        }
        let walk = WatchRecordedWalk(
            sessionID: UUID(),
            startedAt: Self.start,
            endedAt: Self.start,
            distanceMeters: 0,
            activeSeconds: 0,
            fixes: fixes
        )

        #expect(walk.isWorthKeeping == keeps)
    }
}
