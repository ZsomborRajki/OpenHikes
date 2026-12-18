//
//  SustainedSpeedTests.swift
//  OpenHikesDataTests
//
//  A hike's Max Speed, held to the walks that used to break it. The figure
//  was the fastest single segment of the route under the on-foot ceiling, so
//  one fix in the wrong place decided it: ordinary walks read 27 km/h, a
//  hair under that ceiling, wherever the signal had been weak.
//
//  Every route here is walked north along a meridian at a known pace, so
//  each expectation is a speed worked out by hand and none is read back from
//  the code under test.
//

import CoreLocation
import Foundation
@testable import OpenHikesData
import RealModule
import Testing

// swiftlint:disable no_magic_numbers

@Suite("A route's fastest speed")
struct SustainedSpeedTests {
    /// An easy walk, in metres per second: 5 km/h.
    private static let pace = 1.4
    /// How close a speed has to be to count as the one expected.
    private static let tolerance = 0.05

    private static let start = Date(timeIntervalSince1970: 1_750_000_000)

    /// One metre north of the origin, in degrees, by the geometry the
    /// statistics measure with.
    private static let degreesPerMeter = 0.001 / RouteGeometry.distanceMeters(
        from: CLLocationCoordinate2D(latitude: 0, longitude: 0),
        to: CLLocationCoordinate2D(latitude: 0.001, longitude: 0)
    )

    /// A fix `along` metres up the trail and `aside` metres east of it,
    /// `seconds` into the walk.
    private static func fix(
        along: Double,
        at seconds: TimeInterval?,
        aside: Double = 0,
        provenance: RouteProvenance? = nil,
        boundary: RouteBoundary? = nil
    ) -> RouteCoordinate {
        RouteCoordinate(
            latitude: along * degreesPerMeter,
            longitude: aside * degreesPerMeter,
            timestamp: seconds.map(start.addingTimeInterval),
            provenance: provenance,
            boundary: boundary
        )
    }

    /// A stretch walked up the trail at one speed, a fix every `interval`
    /// seconds: from `origin` metres at `clock` seconds, for `duration`. The
    /// fix at the start is left out of every stretch but a route's first, so
    /// stretches join into one walk.
    private static func stretch(
        for duration: TimeInterval,
        from origin: Double = 0,
        at clock: TimeInterval = 0,
        speed: Double = pace,
        every interval: TimeInterval = 7,
        includingStart: Bool = false
    ) -> [RouteCoordinate] {
        stride(from: includingStart ? 0 : interval, through: duration, by: interval).map { elapsed in
            fix(along: origin + speed * elapsed, at: clock + elapsed)
        }
    }

    private static func statistics(of route: [RouteCoordinate]) -> HikeRouteStatistics {
        HikeRouteStatistics(distanceMeters: route.lengthMeters, route: route)
    }

    /// The hike's Max Speed, in metres per second.
    private static func fastest(of route: [RouteCoordinate]) -> Double? {
        statistics(of: route).maxSpeed?.converted(to: .metersPerSecond).value
    }

    /// What the windows alone measure, before the statistics hold it to the
    /// walk's average. The routes that ask this are mostly something other
    /// than a walk, a lift or a bridged gap, so their average is no walking
    /// pace either.
    private static func sustained(of route: [RouteCoordinate]) -> Double? {
        var accumulator = SustainedSpeedAccumulator()
        for point in route {
            accumulator.record(point)
        }
        return accumulator.metersPerSecond
    }

    // MARK: A walk at one pace

    @Test("a steady walk's fastest speed is its pace")
    func steadyWalk() throws {
        let route = Self.stretch(for: 700, includingStart: true)
        let fastest = try #require(Self.fastest(of: route))
        #expect(fastest.isApproximatelyEqual(to: Self.pace, absoluteTolerance: Self.tolerance))
    }

    /// The shape of the report: a fix lands 15 m ahead of the one before it
    /// and two seconds after it, as a receiver does when it finds the hiker
    /// again. That one segment is 7.5 m/s, 27 km/h, and it is under the
    /// ceiling that leaves a segment out, so it was the hike's Max Speed.
    @Test("one fix in the wrong place isn't the walk's fastest speed")
    func oneMisplacedFix() throws {
        var route = Self.stretch(for: 294, includingStart: true)
        route.append(Self.fix(along: Self.pace * 294 + 15, at: 296))
        route += Self.stretch(for: 406, from: Self.pace * 294, at: 294)
        let fastest = try #require(Self.fastest(of: route))
        #expect(fastest.isApproximatelyEqual(to: Self.pace, absoluteTolerance: Self.tolerance))
    }

    /// A minute and a half under trees or in a gorge: every fix is kept,
    /// because each claims an accuracy inside the recorder's filter, and each
    /// is 25 m off the trail on the other side from the last. Fix to fix
    /// that is 51 m every seven seconds, 26 km/h, for as long as it lasts.
    ///
    /// The fixes alternate, which is the worst the rule can be handed: both
    /// ends of every window are wrong in opposite directions. It still reads
    /// a brisk walk.
    @Test("a stretch of weak signal isn't the walk's fastest speed")
    func weakSignal() throws {
        var route = Self.stretch(for: 301, includingStart: true)
        route += Self.stretch(for: 91, from: Self.pace * 301, at: 301).enumerated().map { index, point in
            var scattered = point
            scattered.longitude = (index.isMultiple(of: 2) ? 25 : -25) * Self.degreesPerMeter
            return scattered
        }
        route += Self.stretch(for: 308, from: Self.pace * 392, at: 392)
        let fastest = try #require(Self.fastest(of: route))
        #expect(fastest >= Self.pace - Self.tolerance)
        #expect(fastest < 2.2)
    }

    // MARK: A speed that was kept up

    /// What the figure is for. A minute and a half at a jog on the way down,
    /// a fix every four seconds, is long enough to be measured twice over.
    @Test("a pace kept up for a minute is the walk's fastest speed")
    func jog() throws {
        var route = Self.stretch(for: 301, includingStart: true)
        route += Self.stretch(for: 92, from: Self.pace * 301, at: 301, speed: 3, every: 4)
        route += Self.stretch(for: 301, from: Self.pace * 301 + 3 * 92, at: 393)
        let fastest = try #require(Self.fastest(of: route))
        #expect(fastest.isApproximatelyEqual(to: 3, absoluteTolerance: Self.tolerance))
    }

    /// 111 m in half a minute and then 111 m in five: the first leg alone is
    /// 3.7 m/s, and nothing after it bears that out. Two fixes cannot tell a
    /// sprint from a fix in the wrong place, so the speed reported is one the
    /// stretch after it held too, and here that is the walk's average.
    @Test("a speed nothing after it bears out isn't the walk's fastest")
    func oneFastLeg() throws {
        let route = [
            Self.fix(along: 0, at: 0),
            Self.fix(along: 111, at: 30),
            Self.fix(along: 222, at: 330),
        ]
        let statistics = Self.statistics(of: route)
        let fastest = try #require(statistics.maxSpeed).converted(to: .metersPerSecond).value
        let average = try #require(statistics.averageSpeed).converted(to: .metersPerSecond).value
        #expect(fastest < 1)
        #expect(fastest.isApproximatelyEqual(to: average, absoluteTolerance: 1e-9))
    }

    /// Why the speed is held over two half-minutes in a row and not measured
    /// over one whole minute: out for 35 seconds and straight back. End to
    /// end the minute goes nowhere. Each half is the pace it was walked at.
    @Test("a turn back between the two halves costs the speed nothing")
    func hairpin() throws {
        let out = Self.stretch(for: 35, includingStart: true)
        let back = stride(from: 7.0, through: 35, by: 7).map { elapsed in
            Self.fix(along: Self.pace * (35 - elapsed), at: 35 + elapsed)
        }
        let fastest = try #require(Self.fastest(of: out + back))
        #expect(fastest.isApproximatelyEqual(to: Self.pace, absoluteTolerance: Self.tolerance))
    }

    /// A path that turns back on itself every 21 m, each leg a metre up the
    /// slope from the last. End to end, half a minute of it is six metres,
    /// so every window reads a crawl. Along the line it was a walk, and the
    /// walk's fastest stretch was not slower than the whole of it.
    @Test("a trail that doubles back reads no slower than the walk's average")
    func tightZigzag() throws {
        let route = (0...120).map { index in
            let leg = index % 6
            return Self.fix(along: Double(index), at: Double(index) * 5, aside: Double(leg <= 3 ? leg : 6 - leg) * 7)
        }
        let statistics = Self.statistics(of: route)
        let fastest = try #require(statistics.maxSpeed).converted(to: .metersPerSecond).value
        let average = try #require(statistics.averageSpeed).converted(to: .metersPerSecond).value
        #expect(try #require(Self.sustained(of: route)) < 0.5)
        #expect(average.isApproximatelyEqual(to: Self.pace, absoluteTolerance: Self.tolerance))
        #expect(fastest.isApproximatelyEqual(to: average, absoluteTolerance: 1e-9))
    }

    // MARK: What is not a walking speed

    /// A pause by hand at one car park and a resume at the next: two
    /// kilometres in ten minutes that nobody walked.
    @Test("nothing is measured across a pause")
    func pause() throws {
        var route = Self.stretch(for: 140, includingStart: true)
        route.append(Self.fix(along: 2196, at: 740, boundary: .paused))
        route += Self.stretch(for: 140, from: 2196, at: 740)
        let fastest = try #require(Self.sustained(of: route))
        #expect(fastest.isApproximatelyEqual(to: Self.pace, absoluteTolerance: Self.tolerance))
    }

    /// The recording lost the hiker for four minutes and the matcher drew a
    /// mapped trail across the gap: 1,200 m, clocked evenly at 5 m/s. The
    /// line is an inference and so is every speed along it.
    @Test("nothing is measured along a stretch nobody recorded")
    func inferredStretch() throws {
        var route = Self.stretch(for: 140, includingStart: true)
        route += stride(from: 24.0, through: 240, by: 24).map { elapsed in
            Self.fix(along: 196 + 5 * elapsed, at: 140 + elapsed, provenance: .inferred)
        }
        route += Self.stretch(for: 140, from: 1396, at: 380)
        let fastest = try #require(Self.sustained(of: route))
        #expect(fastest.isApproximatelyEqual(to: Self.pace, absoluteTolerance: Self.tolerance))
    }

    /// An imported file with a chairlift in it, at 10 m/s. Nobody filtered
    /// it, and the lift is not the walk's speed, at its ends either.
    @Test("a stretch faster than anyone walks is left out")
    func chairlift() throws {
        var route = Self.stretch(for: 120, every: 5, includingStart: true)
        route += Self.stretch(for: 180, from: 168, at: 120, speed: 10, every: 5)
        route += Self.stretch(for: 120, from: 1968, at: 300, every: 5)
        let fastest = try #require(Self.sustained(of: route))
        #expect(fastest.isApproximatelyEqual(to: Self.pace, absoluteTolerance: Self.tolerance))
    }

    /// The average of such a route is the lift's too, and the hike's Max
    /// Speed is not raised to it.
    @Test("a route with only a chairlift in it has no fastest speed")
    func onlyChairlift() {
        #expect(Self.fastest(of: Self.stretch(for: 180, speed: 10, every: 5, includingStart: true)) == nil)
    }

    /// A drive saved as a hike, with a walk from the car park at the end of
    /// it. The walk is the only walking speed in it, and the drive's average
    /// is not a floor under that.
    @Test("an average faster than anyone walks raises nothing")
    func mostlyADrive() throws {
        var route = Self.stretch(for: 600, speed: 20, every: 5, includingStart: true)
        route += Self.stretch(for: 140, from: 12_000, at: 600)
        let statistics = Self.statistics(of: route)
        let fastest = try #require(statistics.maxSpeed).converted(to: .metersPerSecond).value
        #expect(try #require(statistics.averageSpeed).converted(to: .metersPerSecond).value > 8)
        #expect(fastest.isApproximatelyEqual(to: Self.pace, absoluteTolerance: Self.tolerance))
    }

    // MARK: Too little to say

    /// Forty-two seconds hold one half-minute and not a second.
    @Test("a walk too short to hold a speed twice has no fastest speed")
    func tooShort() {
        #expect(Self.fastest(of: Self.stretch(for: 42, includingStart: true)) == nil)
    }

    @Test("standing still has no fastest speed")
    func standingStill() {
        let route = (0..<5).map { index in Self.fix(along: 0, at: Double(index) * 60) }
        #expect(Self.fastest(of: route) == nil)
    }

    @Test("a route with no clock has no fastest speed")
    func noClock() {
        let route = (0..<20).map { index in Self.fix(along: Double(index) * 10, at: nil) }
        #expect(Self.fastest(of: route) == nil)
    }

    // MARK: A clock with holes in it

    /// A GPX file that stamps every other point. The points between say
    /// where the trail went, not when, and the stamped ones still time it.
    @Test("points with no time are passed over")
    func unstampedPoints() throws {
        let route = Self.stretch(for: 700, includingStart: true).enumerated().map { index, point in
            var point = point
            if !index.isMultiple(of: 2) { point.timestamp = nil }
            return point
        }
        let fastest = try #require(Self.fastest(of: route))
        #expect(fastest.isApproximatelyEqual(to: Self.pace, absoluteTolerance: Self.tolerance))
    }

    /// A stamp that goes backwards is no sample: measured from, it would
    /// put a stretch of the walk into less time than it took.
    @Test("a point whose clock goes backwards is passed over")
    func clockGoingBackwards() throws {
        var route = Self.stretch(for: 700, includingStart: true)
        route[50].timestamp = route[20].timestamp
        let fastest = try #require(Self.fastest(of: route))
        #expect(fastest.isApproximatelyEqual(to: Self.pace, absoluteTolerance: Self.tolerance))
    }
}

// swiftlint:enable no_magic_numbers
