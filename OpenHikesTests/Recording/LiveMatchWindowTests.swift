//
//  LiveMatchWindowTests.swift
//  OpenHikesTests
//
//  `HikeRecorder.liveWindowRetainedStart(in:)` bounds what the live matcher is
//  given, by a point count and by a duration. Too generous, and every fix
//  matches a window that keeps growing. Too tight, and it holds a single point,
//  which `scheduleLiveMatching` does not match, so the trail's name stops
//  updating.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Live match window")
struct LiveMatchWindowTests {
    static let start = Date(timeIntervalSince1970: 1_700_000_000)

    static func points(_ count: Int, secondsApart: TimeInterval) -> [RecordingPoint] {
        (0..<count).map { index in
            RecordingPoint(
                latitude: 47.63 + Double(index) * 0.0001,
                longitude: 12.86,
                timestamp: start.addingTimeInterval(Double(index) * secondsApart),
                horizontalAccuracy: 8
            )
        }
    }

    /// Matching needs a leg, and a leg needs two points.
    @Test(
        "a recording too short to have a window keeps all of it",
        arguments: [0, 1, 2]
    )
    func shortRecordingsAreRetainedWhole(count: Int) {
        let points = Self.points(count, secondsApart: 30)

        #expect(HikeRecorder.liveWindowRetainedStart(in: points) == 0)
    }

    @Test("a burst of recent fixes is trimmed to the point cap")
    func recentFixesAreTrimmedToThePointCap() throws {
        let interval = 1.0
        let count = 40
        let points = Self.points(count, secondsApart: interval)

        let retained = HikeRecorder.liveWindowRetainedStart(in: points)

        #expect(retained == count - HikeRecorder.liveMatchingMaximumPoints)
        let latest = try #require(points.last).timestamp
        #expect(
            latest.timeIntervalSince(points[retained].timestamp)
                < HikeRecorder.liveMatchingDuration,
            "even the oldest point kept is inside the window, so only the cap can have trimmed"
        )
    }

    /// The duration trims further than the point cap already did.
    @Test("a sparse recording is trimmed past the point cap by the duration")
    func sparseFixesAreTrimmedByTheDuration() throws {
        let interval = 25.0
        let count = 40
        let points = Self.points(count, secondsApart: interval)

        let retained = HikeRecorder.liveWindowRetainedStart(in: points)

        #expect(
            retained > count - HikeRecorder.liveMatchingMaximumPoints,
            "the duration has to bite harder than the cap here, or this is the previous test again"
        )
        let latest = try #require(points.last).timestamp
        let firstInside = points[retained + 1].timestamp
        #expect(latest.timeIntervalSince(firstInside) <= HikeRecorder.liveMatchingDuration)
        #expect(
            latest.timeIntervalSince(points[retained].timestamp) > HikeRecorder.liveMatchingDuration,
            "the point before the window is the anchor for the leg that crosses into it"
        )
    }

    /// A fix landing exactly `liveMatchingDuration` before the newest one is
    /// inside the window: the bound is `<`, not `<=`.
    @Test("a fix exactly on the window edge is inside it")
    func aFixOnTheEdgeIsRetained() throws {
        let interval = 30.0
        let count = 10
        let points = Self.points(count, secondsApart: interval)

        let retained = HikeRecorder.liveWindowRetainedStart(in: points)

        let latest = try #require(points.last).timestamp
        #expect(
            latest.timeIntervalSince(points[retained + 1].timestamp)
                == HikeRecorder.liveMatchingDuration,
            "these are spaced to put a fix exactly on the edge; it must be the first one kept"
        )
        #expect(
            points.count - retained == 4,
            "one point outside the window as an anchor, three inside it"
        )
    }

    @Test("a window whose points are all stale still keeps a matchable leg")
    func aStaleRecordingKeepsALeg() {
        let interval = 1000.0
        let count = 5
        let points = Self.points(count, secondsApart: interval)

        let retained = HikeRecorder.liveWindowRetainedStart(in: points)

        #expect(points.count - retained == 2)
    }
}
