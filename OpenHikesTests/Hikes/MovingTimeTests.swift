//
//  MovingTimeTests.swift
//  OpenHikesTests
//
//  Where moving ends and stopped begins, which is what sets a hike's two average
//  speeds apart. The fixtures are built in meters per second and seconds, so a
//  test can name the boundary it is about.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Moving time")
struct MovingTimeTests {
    private static let start = Date(timeIntervalSince1970: 1_750_000_000)
    /// From the mean radius ``RouteGeometry`` uses, so that a leg asked for at
    /// 1.4 m/s measures back as 1.4 m/s.
    private static let metersPerDegreeLatitude = 2 * Double.pi * 6_371_008.8 / 360

    private struct Leg {
        let seconds: Int
        let metersPerSecond: Double
    }

    /// One point per second along a due-north line, so a leg's speed is exactly
    /// what it was asked for.
    private static func walk(_ legs: [Leg]) -> [RouteCoordinate] {
        var points: [RouteCoordinate] = []
        var latitude = 47.63
        var second = 0
        points.append(
            RouteCoordinate(
                latitude: latitude,
                longitude: 12.86,
                timestamp: start
            )
        )
        for leg in legs {
            let step = leg.metersPerSecond / metersPerDegreeLatitude
            for _ in 0..<leg.seconds {
                latitude += step
                second += 1
                points.append(
                    RouteCoordinate(
                        latitude: latitude,
                        longitude: 12.86,
                        timestamp: start.addingTimeInterval(Double(second))
                    )
                )
            }
        }
        return points
    }

    /// A due-north line stamped with the seconds given, in the order given. Its
    /// points are far enough apart that every window the rule can judge is a
    /// walk.
    private static func walk(seconds: [Double]) -> [RouteCoordinate] {
        seconds.enumerated().map { index, second in
            RouteCoordinate(
                latitude: 47.63 + Double(index) * 140 / metersPerDegreeLatitude,
                longitude: 12.86,
                timestamp: start.addingTimeInterval(second)
            )
        }
    }

    private static func statistics(for route: [RouteCoordinate]) -> HikeRouteStatistics {
        var meters = 0.0
        for (previous, next) in zip(route, route.dropFirst()) {
            meters += RouteGeometry.distanceMeters(
                from: previous.clCoordinate,
                to: next.clCoordinate
            )
        }
        return HikeRouteStatistics(distanceMeters: meters, route: route)
    }

    private static let walkingSpeed = 1.4

    @Test("a long stop is left out of the moving clock")
    func aLunchStopIsNotWalking() throws {
        let stats = Self.statistics(
            for: Self.walk([
                Leg(seconds: 600, metersPerSecond: Self.walkingSpeed),
                Leg(seconds: 1800, metersPerSecond: 0),
                Leg(seconds: 600, metersPerSecond: Self.walkingSpeed),
            ])
        )
        let duration = try #require(stats.duration)
        let moving = try #require(stats.movingDuration)

        #expect(duration == 3000)
        // The two 600-second legs, give or take the window's own length: the
        // rule is equally slow to see the stop and the walk resuming, so the
        // two errors roughly cancel.
        #expect(
            moving.isApproximatelyEqual(
                to: 1200,
                absoluteTolerance: RecordingDistanceAccumulator.stationaryInterval * 2
            ),
            "expected about 1200 s of moving time, got \(moving)"
        )
        let elapsedAverage = try #require(stats.averageMetersPerSecond)
        let movingAverage = try #require(stats.movingAverageMetersPerSecond)
        #expect(movingAverage.isApproximatelyEqual(to: Self.walkingSpeed, absoluteTolerance: 0.15))
        #expect(movingAverage > elapsedAverage * 2)
    }

    /// Paused at one trailhead, driven to the next, resumed: a long span and a
    /// large displacement, which without the boundary is what walking looks
    /// like.
    @Test("a pause is not moving time, however far the hiker went during it")
    func aPauseIsNotMovingTime() throws {
        let walkedOut = Self.walk([Leg(seconds: 600, metersPerSecond: Self.walkingSpeed)])
        let lastPoint = try #require(walkedOut.last)
        let drivenLatitude = lastPoint.latitude + 5000 / Self.metersPerDegreeLatitude
        let resumeTime = Self.start.addingTimeInterval(600 + 3600)
        var route = walkedOut
        route.append(
            RouteCoordinate(
                latitude: drivenLatitude,
                longitude: 12.86,
                timestamp: resumeTime,
                boundary: .paused
            )
        )
        for second in 1...600 {
            route.append(
                RouteCoordinate(
                    latitude: drivenLatitude
                        + Double(second) * Self.walkingSpeed / Self.metersPerDegreeLatitude,
                    longitude: 12.86,
                    timestamp: resumeTime.addingTimeInterval(Double(second))
                )
            )
        }

        let moving = try #require(Self.statistics(for: route).movingDuration)
        #expect(
            moving.isApproximatelyEqual(
                to: 1200,
                absoluteTolerance: RecordingDistanceAccumulator.stationaryInterval * 2
            ),
            "expected about 1200 s of walking either side of the pause, got \(moving)"
        )

        // Without the boundary the drive is booked as walking.
        let flattened = route.map { point -> RouteCoordinate in
            var stripped = point
            stripped.boundary = nil
            return stripped
        }
        let flattenedMoving = try #require(Self.statistics(for: flattened).movingDuration)
        #expect(flattenedMoving > moving + 3000)
    }

    /// The point that carries the boundary has to become the reference for the
    /// next interval, or the leg after every pause is lost: a second at 1 Hz,
    /// minutes on a sparse GPX.
    ///
    /// Compared exactly, because a tolerance wide enough for the window's lag
    /// would hide the missing leg.
    @Test("the leg walked straight after a resume is counted")
    func theFirstLegAfterAResumeIsCounted() throws {
        let metersWalked = Self.walkingSpeed * 600
        let route = [
            RouteCoordinate(latitude: 47.63, longitude: 12.86, timestamp: Self.start),
            RouteCoordinate(
                latitude: 47.63 + metersWalked / Self.metersPerDegreeLatitude,
                longitude: 12.86,
                timestamp: Self.start.addingTimeInterval(600)
            ),
            RouteCoordinate(
                latitude: 47.70,
                longitude: 12.86,
                timestamp: Self.start.addingTimeInterval(4200),
                boundary: .paused
            ),
            RouteCoordinate(
                latitude: 47.70 + metersWalked / Self.metersPerDegreeLatitude,
                longitude: 12.86,
                timestamp: Self.start.addingTimeInterval(4800)
            ),
        ]

        let moving = try #require(Self.statistics(for: route).movingDuration)

        #expect(moving == 1200)
    }

    /// An unjudgeable window counts as movement, so that the head of a route is
    /// not deducted.
    @Test("a walk with no stops reports one number twice")
    func anUninterruptedWalkAgreesWithItself() throws {
        let stats = Self.statistics(
            for: Self.walk([Leg(seconds: 900, metersPerSecond: Self.walkingSpeed)])
        )
        let locale = Locale(identifier: "de_DE")
        let moving = try #require(stats.movingAverageMetersPerSecond)
        let overall = try #require(stats.averageMetersPerSecond)

        #expect(stats.movingDuration == stats.duration)
        #expect(moving == overall)
        #expect(HikeFormat.speed(moving, locale: locale) == HikeFormat.speed(overall, locale: locale))
    }

    @Test("a slow but steady walk is still walking")
    func aPlodCountsAsMovement() {
        let stats = Self.statistics(
            for: Self.walk([Leg(seconds: 900, metersPerSecond: 1)])
        )

        #expect(stats.movingDuration == stats.duration)
    }

    @Test("moving time never exceeds elapsed time", arguments: [0.0, 0.3, 1.4, 3.0])
    func movingTimeIsBoundedByElapsed(metersPerSecond: Double) throws {
        let stats = Self.statistics(
            for: Self.walk([
                Leg(seconds: 300, metersPerSecond: metersPerSecond),
                Leg(seconds: 300, metersPerSecond: 0),
                Leg(seconds: 300, metersPerSecond: metersPerSecond),
            ])
        )
        let duration = try #require(stats.duration)

        #expect((stats.movingDuration ?? 0) <= duration)
    }

    /// The cost of presuming movement where a window cannot be judged.
    @Test("a recording that never moves books at most one unjudged window")
    func standingStillIsNotAWalk() {
        let stats = Self.statistics(
            for: Self.walk([Leg(seconds: 900, metersPerSecond: 0)])
        )

        #expect(
            (stats.movingDuration ?? 0)
                <= RecordingDistanceAccumulator.stationaryInterval + 1
        )
    }

    /// Sparse enough that even the first window can be judged, as a stationary
    /// recording is once the distance filter widens.
    @Test("two fixes in one place half an hour apart are not a walk")
    func aSparseStandstillHasNoMovingTime() {
        let route = [
            RouteCoordinate(latitude: 47.63, longitude: 12.86, timestamp: Self.start),
            RouteCoordinate(
                latitude: 47.63002,
                longitude: 12.86,
                timestamp: Self.start.addingTimeInterval(1800)
            ),
        ]
        let stats = Self.statistics(for: route)

        #expect(stats.duration == 1800)
        #expect(stats.movingDuration == nil)
        #expect(stats.movingAverageMetersPerSecond == nil)
    }

    @Test("a single point has neither clock")
    func aSinglePointHasNoDuration() {
        let stats = Self.statistics(
            for: [RouteCoordinate(latitude: 47.63, longitude: 12.86, timestamp: Self.start)]
        )

        #expect(stats.duration == nil)
        #expect(stats.movingDuration == nil)
        #expect(stats.movingAverageMetersPerSecond == nil)
    }

    @Test("a route with no elapsed time has no moving average")
    func aZeroDurationRouteHasNoMovingAverage() {
        let route = (0..<50).map { step in
            RouteCoordinate(
                latitude: 47.63 + Double(step) * 1e-4,
                longitude: 12.86,
                timestamp: Self.start
            )
        }
        let stats = Self.statistics(for: route)

        #expect(stats.duration == nil)
        #expect(stats.movingDuration == nil)
        #expect(stats.movingAverageMetersPerSecond == nil)
    }

    /// Kept as a reference, the sample out of order would have the next one
    /// measured from 50 seconds in the past, and book 250 seconds of walking
    /// inside a 200-second hike.
    @Test("a timestamp out of order cannot be double-counted")
    func aReversedTimestampIsNotAReference() throws {
        let stats = Self.statistics(for: Self.walk(seconds: [0, 100, 50, 200]))
        let duration = try #require(stats.duration)
        let moving = try #require(stats.movingDuration)

        #expect(duration == 200)
        #expect(moving <= duration)
        // 0→100 and 100→200, with the sample between them ignored.
        #expect(moving == 200)
    }

    /// The hike ends before the furthest point of its own clock, so there is
    /// less elapsed time than movement, and the smaller number wins.
    @Test("a route that ends early reports no more movement than clock")
    func aRouteEndingBackwardsIsBoundedByItsClock() throws {
        let stats = Self.statistics(for: Self.walk(seconds: [0, 100, 50]))
        let duration = try #require(stats.duration)

        #expect(duration == 50)
        #expect((stats.movingDuration ?? 0) <= duration)
    }

    /// An imported route has no Core Motion verdict, so the rule reads none.
    @Test("an imported route is judged the same as a recorded one")
    func motionFlagsChangeNothing() throws {
        let legs = [
            Leg(seconds: 300, metersPerSecond: Self.walkingSpeed),
            Leg(seconds: 600, metersPerSecond: 0),
            Leg(seconds: 300, metersPerSecond: Self.walkingSpeed),
        ]
        let imported = Self.walk(legs)
        let recorded = imported.map { point in
            var copy = point
            copy.motion = .nonPedestrian
            return copy
        }

        let importedMoving = try #require(Self.statistics(for: imported).movingDuration)
        let recordedMoving = try #require(Self.statistics(for: recorded).movingDuration)
        #expect(importedMoving == recordedMoving)
    }

    @Test("the stillness rate is the recording path's, not a second one")
    func theRateComesFromTheRecordingPolicy() {
        #expect(
            MovingTimeAccumulator.stillnessRate
                == RecordingDistanceAccumulator.stationaryNetDisplacement
                    / RecordingDistanceAccumulator.stationaryInterval
        )
        // And the fix policy's: the smallest displacement it accepts over the
        // longest it waits for one.
        #expect(
            MovingTimeAccumulator.stillnessRate
                == RecordingFixPolicy.minimumDisplacement / RecordingFixPolicy.maximumInterval
        )
    }
}
