//
//  RecordingSpeedTests.swift
//  OpenHikesTests
//
//  The moving clock and the live speed of ``RecordingDistanceAccumulator``.
//

import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Recording speed and moving time")
struct RecordingSpeedTests {
    private let start = Date(timeIntervalSince1970: 1_750_000_000)

    private func point(
        metersNorth: Double,
        at offset: TimeInterval,
        flags: RecordingPointFlags = []
    ) -> RecordingPoint {
        RecordingPoint(
            latitude: 47.63 + metersNorth / 111_000,
            longitude: 12.86,
            timestamp: start.addingTimeInterval(offset),
            horizontalAccuracy: 8,
            flags: flags
        )
    }

    /// Walks north at a steady `metersPerSecond`, one fix every ten seconds.
    private func walk(
        _ accumulator: inout RecordingDistanceAccumulator,
        metersPerSecond: Double,
        seconds: TimeInterval,
        from offset: TimeInterval = 0,
        startingAt metersNorth: Double = 0
    ) {
        for step in stride(from: 0.0, through: seconds, by: 10) {
            accumulator.append(
                point(
                    metersNorth: metersNorth + step * metersPerSecond,
                    at: offset + step
                )
            )
        }
    }

    // MARK: Moving time

    @Test("standing still stops the moving clock but not the elapsed one")
    func stationaryTimeIsNotMovingTime() {
        var accumulator = RecordingDistanceAccumulator()
        walk(&accumulator, metersPerSecond: 1.4, seconds: 300)
        let movingWhileWalking = accumulator.movingSeconds

        // Ten minutes at the viewpoint, with the fixes still coming.
        for step in stride(from: 310.0, through: 900, by: 10) {
            accumulator.append(point(metersNorth: 420, at: step))
        }

        #expect(movingWhileWalking > 250)
        #expect(accumulator.isStationary)
        // Time counts as moving until a whole window shows otherwise, so a
        // stop adds up to one interval of it.
        #expect(
            accumulator.movingSeconds
                < movingWhileWalking
                + RecordingDistanceAccumulator.stationaryInterval
        )
    }

    @Test("a pause is not booked as walking when the recording resumes")
    func resumingDoesNotBookThePause() {
        var accumulator = RecordingDistanceAccumulator()
        walk(&accumulator, metersPerSecond: 1.4, seconds: 300)
        let beforePause = accumulator.movingSeconds

        // An hour's pause, ended a kilometre down the trail.
        accumulator.append(
            point(metersNorth: 1420, at: 3900, flags: [.resumed])
        )
        walk(
            &accumulator,
            metersPerSecond: 1.4,
            seconds: 300,
            from: 3910,
            startingAt: 1420
        )

        #expect(accumulator.movingSeconds > beforePause)
        #expect(accumulator.movingSeconds < beforePause + 400)
    }

    // MARK: Live speed

    @Test("a window shorter than the minimum span reports no live speed")
    func shortWindowHasNoLiveSpeed() {
        var accumulator = RecordingDistanceAccumulator()
        walk(
            &accumulator,
            metersPerSecond: 1.4,
            seconds: RecordingDistanceAccumulator.minimumRecentSpeedSpan - 20
        )

        #expect(accumulator.recentSpeedMetersPerSecond == nil)
    }

    @Test("a steady walk reports the speed it is actually walking")
    func steadyWalkReportsItsSpeed() throws {
        var accumulator = RecordingDistanceAccumulator()
        walk(&accumulator, metersPerSecond: 1.4, seconds: 600)

        let speed = try #require(accumulator.recentSpeedMetersPerSecond)
        #expect(speed.isApproximatelyEqual(to: 1.4, absoluteTolerance: 0.05))
    }

    @Test("the live speed follows a change of pace the average cannot")
    func liveSpeedLeadsTheAverage() throws {
        var accumulator = RecordingDistanceAccumulator()
        walk(&accumulator, metersPerSecond: 0.8, seconds: 3600)
        let averageWhileStrolling = try #require(
            accumulator.averageSpeedMetersPerSecond
        )

        walk(
            &accumulator,
            metersPerSecond: 2.0,
            seconds: 400,
            from: 3610,
            startingAt: 3600 * 0.8
        )

        let live = try #require(accumulator.recentSpeedMetersPerSecond)
        let average = try #require(accumulator.averageSpeedMetersPerSecond)
        #expect(live.isApproximatelyEqual(to: 2.0, absoluteTolerance: 0.1))
        // Under seven minutes against an hour: the average gains 0.12 m/s.
        #expect(average - averageWhileStrolling < 0.15)
    }

    @Test("the live speed forgets the far side of its window")
    func liveSpeedForgetsOlderWalking() throws {
        var accumulator = RecordingDistanceAccumulator()
        walk(&accumulator, metersPerSecond: 2.0, seconds: 1800)
        walk(
            &accumulator,
            metersPerSecond: 0.7,
            seconds: RecordingDistanceAccumulator.recentSpeedWindow * 2,
            from: 1810,
            startingAt: 1800 * 2.0
        )

        let speed = try #require(accumulator.recentSpeedMetersPerSecond)
        #expect(speed.isApproximatelyEqual(to: 0.7, absoluteTolerance: 0.05))
    }

    /// A stop takes its wander back out of the distance, which leaves the newest
    /// total below one taken minutes earlier.
    @Test("a retracted distance reports a standstill, not a negative speed")
    func retractedDistanceCannotGoNegative() throws {
        var accumulator = RecordingDistanceAccumulator()
        walk(&accumulator, metersPerSecond: 1.4, seconds: 200)
        // Ten minutes of GPS jitter around one spot.
        for step in stride(from: 210.0, through: 800, by: 10) {
            let jitter = Double((Int(step / 10) % 3) - 1) * 3
            accumulator.append(point(metersNorth: 280 + jitter, at: step))
        }

        let speed = try #require(accumulator.recentSpeedMetersPerSecond)
        #expect(accumulator.isStationary)
        #expect(speed >= 0)
        #expect(speed < 0.1)
    }

    /// `RecordingFixPolicy` refuses a reordered pair live, so only a journal
    /// replayed after a crash can bring one.
    @Test("a point that does not advance the clock cannot anchor the window")
    func reorderedPointDoesNotAnchorTheWindow() throws {
        var accumulator = RecordingDistanceAccumulator()
        walk(&accumulator, metersPerSecond: 1.4, seconds: 300)
        let before = try #require(accumulator.recentSpeedMetersPerSecond)

        accumulator.append(point(metersNorth: 420, at: 100))

        let after = try #require(accumulator.recentSpeedMetersPerSecond)
        #expect(after == before)
    }
}
