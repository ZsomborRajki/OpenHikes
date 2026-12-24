//
//  HikeStatisticsTests.swift
//  OpenHikesDataTests
//
//  A hike's figures off routes as GPX files carry them: heights missing, times
//  missing, or times that never advance. A figure is either right or absent.
//  `SustainedSpeedTests` has the rest of Max Speed, and `PauseElevationTests`
//  the climb across a pause.
//

import CoreLocation
import Foundation
@testable import OpenHikesData
import RealModule
import Testing

@Suite("Hike statistics")
struct HikeStatisticsTests {
    private static let start = Date(timeIntervalSince1970: 1_750_000_000)

    private static func statistics(of route: [RouteCoordinate]) -> HikeRouteStatistics {
        HikeRouteStatistics(distanceMeters: route.lengthMeters, route: route)
    }

    // MARK: Elevation

    /// The fixture climbs 100→150→220, drops to 180, climbs to 260 and drops
    /// to 240. The difference between its extremes would be 160 of climb and
    /// no descent.
    @Test("gain and loss accumulate every step, not just the extremes")
    func elevationGainAndLoss() throws {
        let stats = Self.statistics(of: Fixture.ridgeRoute)
        #expect(try #require(stats.elevation.gainMeters) == 200)
        #expect(try #require(stats.elevation.lossMeters) == 60)
        #expect(try #require(stats.elevation.highMeters) == 260)
        #expect(try #require(stats.elevation.lowMeters) == 100)
    }

    @Test("a route without elevation reports no elevation stats")
    func elevationAbsent() {
        let stats = Self.statistics(of: [
            RouteCoordinate(latitude: 47.63, longitude: 12.86),
            RouteCoordinate(latitude: 47.64, longitude: 12.86),
        ])
        #expect(stats.elevation.gainMeters == nil)
        #expect(stats.elevation.lossMeters == nil)
        #expect(stats.elevation.highMeters == nil)
        #expect(stats.elevation.lowMeters == nil)
    }

    @Test("a single elevation reading gives extremes but no gain or loss")
    func elevationSinglePoint() {
        let stats = Self.statistics(of: [
            RouteCoordinate(latitude: 47.63, longitude: 12.86, elevation: 600),
            RouteCoordinate(latitude: 47.64, longitude: 12.86),
        ])
        #expect(stats.elevation.gainMeters == nil)
        #expect(stats.elevation.lossMeters == nil)
        #expect(stats.elevation.highMeters == 600)
    }

    @Test("flat sections count as neither climb nor descent")
    func flatSections() throws {
        let stats = Self.statistics(of: (0..<4).map { index in
            RouteCoordinate(latitude: 47.63 + Double(index) * 0.001, longitude: 12.86, elevation: 600)
        })
        #expect(try #require(stats.elevation.gainMeters) == 0)
        #expect(try #require(stats.elevation.lossMeters) == 0)
    }

    /// 2,000 heights that wander 1.5 m either side of one, as a receiver's do
    /// on level ground. Every rise added up gives 916 m.
    @Test("a level route recorded with noisy altitude reports almost no climb")
    func noisyLevelRouteReportsNoClimb() throws {
        let stats = Self.statistics(of: (0..<2000).map { index in
            RouteCoordinate(
                latitude: 47.63 + Double(index) * 0.00001,
                longitude: 12.86,
                elevation: 600 + 1.5 * sin(Double(index))
            )
        })
        #expect(try #require(stats.elevation.gainMeters) < 10)
    }

    // MARK: Time

    @Test("duration spans the first and last timestamped points")
    func duration() throws {
        let stats = Self.statistics(of: Fixture.ridgeRoute)
        #expect(try #require(stats.duration) == 5 * 60)
        #expect(stats.startDate == Fixture.ridgeRoute.first?.timestamp)
        #expect(stats.endDate == Fixture.ridgeRoute.last?.timestamp)
    }

    @Test("an untimed route has no duration and no speeds")
    func durationAbsent() {
        let stats = Self.statistics(of: [
            RouteCoordinate(latitude: 47.63, longitude: 12.86, elevation: 600),
            RouteCoordinate(latitude: 47.64, longitude: 12.86, elevation: 610),
        ])
        #expect(stats.duration == nil)
        #expect(stats.averageMetersPerSecond == nil)
        #expect(stats.maxMetersPerSecond == nil)
    }

    /// Some exporters stamp every point with the same instant.
    @Test("identical timestamps yield no duration rather than a division by zero")
    func durationZeroSpan() {
        let stats = Self.statistics(of: (0..<3).map { index in
            RouteCoordinate(
                latitude: 47.63 + Double(index) * 0.001,
                longitude: 12.86,
                elevation: 600,
                timestamp: Self.start
            )
        })
        #expect(stats.duration == nil)
        #expect(stats.averageMetersPerSecond == nil)
        #expect(stats.maxMetersPerSecond == nil)
    }

    // MARK: Average speed

    /// The length given is not the route's own, which is about 1,112 m.
    @Test("average speed is the stored length over the elapsed time")
    func averageSpeed() throws {
        let stats = HikeRouteStatistics(distanceMeters: 1200, route: Fixture.ridgeRoute)
        let speed = try #require(stats.averageMetersPerSecond)
        #expect(speed.isApproximatelyEqual(to: 4, absoluteTolerance: 1e-9))
    }

    /// Four legs of about 111 m with a clock on the last. The whole route over
    /// that leg's time would read four times as fast as it was walked.
    @Test("leading untimed points don't inflate the average speed")
    func averageSpeedWithLeadingUntimedPoints() throws {
        let route = [
            RouteCoordinate(latitude: 47.630, longitude: 12.86),
            RouteCoordinate(latitude: 47.631, longitude: 12.86),
            RouteCoordinate(latitude: 47.632, longitude: 12.86),
            RouteCoordinate(latitude: 47.633, longitude: 12.86, timestamp: Self.start),
            RouteCoordinate(latitude: 47.634, longitude: 12.86, timestamp: Self.start.addingTimeInterval(111)),
        ]
        let stats = Self.statistics(of: route)
        let timedMeters = RouteGeometry.distanceMeters(
            from: route[3].clCoordinate,
            to: route[4].clCoordinate
        )
        let speed = try #require(stats.averageMetersPerSecond)
        #expect(try #require(stats.duration) == 111)
        #expect(speed.isApproximatelyEqual(to: timedMeters / 111, absoluteTolerance: 1e-6))
        // Nothing here is a stop, so the moving average is the same figure.
        let moving = try #require(stats.movingAverageMetersPerSecond)
        #expect(moving.isApproximatelyEqual(to: speed, absoluteTolerance: 1e-6))
    }

    @Test("trailing untimed points don't inflate the average speed")
    func averageSpeedWithTrailingUntimedPoints() throws {
        let route = [
            RouteCoordinate(latitude: 47.630, longitude: 12.86, timestamp: Self.start),
            RouteCoordinate(latitude: 47.631, longitude: 12.86, timestamp: Self.start.addingTimeInterval(111)),
            RouteCoordinate(latitude: 47.632, longitude: 12.86),
            RouteCoordinate(latitude: 47.633, longitude: 12.86),
            RouteCoordinate(latitude: 47.634, longitude: 12.86),
        ]
        let timedMeters = RouteGeometry.distanceMeters(
            from: route[0].clCoordinate,
            to: route[1].clCoordinate
        )
        let speed = try #require(Self.statistics(of: route).averageMetersPerSecond)
        #expect(speed.isApproximatelyEqual(to: timedMeters / 111, absoluteTolerance: 1e-6))
    }

    /// The elapsed clock spans the unstamped points too, so the whole route
    /// counts.
    @Test("untimed points in the middle still count toward the average speed")
    func averageSpeedWithInteriorUntimedPoints() throws {
        let route = [
            RouteCoordinate(latitude: 47.630, longitude: 12.86, timestamp: Self.start),
            RouteCoordinate(latitude: 47.631, longitude: 12.86),
            RouteCoordinate(latitude: 47.632, longitude: 12.86),
            RouteCoordinate(latitude: 47.633, longitude: 12.86, timestamp: Self.start.addingTimeInterval(333)),
        ]
        let speed = try #require(Self.statistics(of: route).averageMetersPerSecond)
        #expect(speed.isApproximatelyEqual(to: route.lengthMeters / 333, absoluteTolerance: 1e-6))
    }

    // MARK: Max speed

    /// Three legs of exactly the half minute a speed is measured over, and no
    /// more, then a slow one.
    @Test("max speed finds the fastest stretch the walk kept up")
    func maxSpeed() throws {
        let stats = Self.statistics(of: [
            RouteCoordinate(latitude: 47.630, longitude: 12.86, timestamp: Self.start),
            RouteCoordinate(latitude: 47.631, longitude: 12.86, timestamp: Self.start.addingTimeInterval(30)),
            RouteCoordinate(latitude: 47.632, longitude: 12.86, timestamp: Self.start.addingTimeInterval(60)),
            RouteCoordinate(latitude: 47.633, longitude: 12.86, timestamp: Self.start.addingTimeInterval(90)),
            RouteCoordinate(latitude: 47.634, longitude: 12.86, timestamp: Self.start.addingTimeInterval(390)),
        ])
        let fastest = try #require(stats.maxMetersPerSecond)
        let average = try #require(stats.averageMetersPerSecond)
        #expect(fastest.isApproximatelyEqual(to: 3.7, absoluteTolerance: 0.1))
        #expect(fastest > average)
    }

    /// 222 m in each 100 s, a jump of 111 m in one second, then half the pace.
    /// The jump is not the figure, and does not lose the one from before it.
    @Test("a segment nobody could have walked isn't the hike's fastest")
    func maxSpeedIgnoresImplausibleSegments() throws {
        let stats = Self.statistics(of: [
            RouteCoordinate(latitude: 47.630, longitude: 12.86, timestamp: Self.start),
            RouteCoordinate(latitude: 47.632, longitude: 12.86, timestamp: Self.start.addingTimeInterval(100)),
            RouteCoordinate(latitude: 47.634, longitude: 12.86, timestamp: Self.start.addingTimeInterval(200)),
            RouteCoordinate(latitude: 47.636, longitude: 12.86, timestamp: Self.start.addingTimeInterval(300)),
            RouteCoordinate(latitude: 47.637, longitude: 12.86, timestamp: Self.start.addingTimeInterval(301)),
            RouteCoordinate(latitude: 47.638, longitude: 12.86, timestamp: Self.start.addingTimeInterval(401)),
            RouteCoordinate(latitude: 47.639, longitude: 12.86, timestamp: Self.start.addingTimeInterval(501)),
            RouteCoordinate(latitude: 47.640, longitude: 12.86, timestamp: Self.start.addingTimeInterval(601)),
        ])
        let fastest = try #require(stats.maxMetersPerSecond)
        #expect(fastest <= MovementThresholds.maximumOnFootSpeed)
        #expect(fastest.isApproximatelyEqual(to: 2.22, absoluteTolerance: 0.1))
    }

    // MARK: Presentation

    @Test("point count and distance mirror the stored route")
    func routeAccessors() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1200, route: Fixture.ridgeRoute)
        #expect(hike.pointCount == Fixture.ridgeRoute.count)
        #expect(hike.distance.unit == .meters)
        #expect(hike.distance.value == 1200)
    }

    /// The hike is dated years back, so that its date and today's can never be
    /// the same.
    @Test("the list subtitle carries both a length and a date")
    func subtitle() {
        let recorded = Date(timeIntervalSince1970: 1_000_000_000)
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1200, date: recorded)
        let halves = hike.subtitle.components(separatedBy: " · ")

        #expect(halves.count == 2)
        #expect(
            halves.first
                == hike.distance.formatted(.measurement(width: .abbreviated, usage: .road))
        )
        #expect(halves.last == recorded.formatted(date: .abbreviated, time: .omitted))
        #expect(halves.last != Date.now.formatted(date: .abbreviated, time: .omitted))
    }

    @Test("the spoken subtitle is the same length in words, and the same date")
    func spokenSubtitle() {
        let recorded = Date(timeIntervalSince1970: 1_000_000_000)
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1200, date: recorded)
        let day = recorded.formatted(date: .abbreviated, time: .omitted)

        #expect(hike.spokenSubtitle == "\(HikeFormat.spokenLength(1200)), \(day)")
    }
}
