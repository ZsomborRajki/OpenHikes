//
//  RecordedMaxSpeedTests.swift
//  OpenHikesTests
//
//  A recorded walk's Max Speed, from the fixes a receiver hands over to the
//  figure the saved hike shows: through ``RecordingFixPolicy``, which decides
//  what is kept, ``RecordingPreparation``, which makes the route, and
//  ``HikeRouteStatistics``, which reads it.
//
//  The walks are the ones a weak signal makes. Each is kept by the policy as
//  it stands, and rightly: every fix is inside the accuracy filter and none
//  implies a speed past the on-foot ceiling. So the saved route holds them,
//  and its fastest segment was 26 to 27 km/h on a walk at 5.
//  ``SustainedSpeedAccumulator`` argues the rule that reads them now, and
//  `SustainedSpeedTests` holds it case by case.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

// swiftlint:disable no_magic_numbers

@Suite("A recording's fastest speed")
struct RecordedMaxSpeedTests {
    /// An easy walk, in metres per second: 5 km/h.
    private static let pace = 1.4

    private static let start = Date(timeIntervalSince1970: 1_750_000_000)
    private static let origin = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)

    /// A degree of latitude and of longitude at the trailhead, in metres, by
    /// the geometry the recorder measures with.
    private static let metersPerDegreeNorth = RouteGeometry.distanceMeters(
        from: origin,
        to: CLLocationCoordinate2D(latitude: origin.latitude + 0.001, longitude: origin.longitude)
    ) * 1000
    private static let metersPerDegreeEast = RouteGeometry.distanceMeters(
        from: origin,
        to: CLLocationCoordinate2D(latitude: origin.latitude, longitude: origin.longitude + 0.001)
    ) * 1000

    /// A fix `along` metres north of the trailhead and `aside` metres east of
    /// the trail, `seconds` into the walk, as a receiver with no course and
    /// no speed of its own reports it.
    private static func fix(
        along: Double,
        at seconds: TimeInterval,
        aside: Double = 0,
        accuracy: CLLocationAccuracy = 8
    ) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(
                latitude: origin.latitude + along / metersPerDegreeNorth,
                longitude: origin.longitude + aside / metersPerDegreeEast
            ),
            altitude: 600,
            horizontalAccuracy: accuracy,
            verticalAccuracy: 5,
            course: -1,
            speed: -1,
            timestamp: start.addingTimeInterval(seconds)
        )
    }

    /// A fix on the trail every seven seconds of walking, from `first` to
    /// `last` seconds: a little under the recorder's distance filter apart.
    private static func walking(from first: TimeInterval, through last: TimeInterval) -> [CLLocation] {
        stride(from: first, through: last, by: 7).map { seconds in
            fix(along: pace * seconds, at: seconds)
        }
    }

    /// The fixes the recorder keeps, each judged against the one kept before
    /// it at the moment it arrived.
    private static func kept(of delivered: [CLLocation]) -> [RecordingPoint] {
        var kept: [RecordingPoint] = []
        for location in delivered
        where RecordingFixPolicy.accepts(location, after: kept.last, now: location.timestamp) {
            kept.append(RecordingPoint(location: location))
        }
        return kept
    }

    /// The route's fastest single segment: what its Max Speed used to be.
    private static func fastestSegment(of route: [RouteCoordinate]) -> Double {
        zip(route, route.dropFirst()).compactMap { from, to -> Double? in
            guard let departed = from.timestamp, let arrived = to.timestamp else { return nil }
            return to.legMeters(from: from) / arrived.timeIntervalSince(departed)
        }
        .max() ?? 0
    }

    private static func savedMaxSpeed(of points: [RecordingPoint]) throws -> (segment: Double, shown: Double) {
        let prepared = try RecordingPreparation.prepare(points: points, startedAt: start)
        let statistics = HikeRouteStatistics(distanceMeters: prepared.distanceMeters, route: prepared.route)
        let shown = try #require(statistics.maxSpeed).converted(to: .metersPerSecond).value
        return (fastestSegment(of: prepared.route), shown)
    }

    /// A minute and a half in a gorge. The receiver still answers, claiming
    /// 35 m, and each answer is 25 m off the trail on the other side from
    /// the last.
    @Test("a stretch of weak signal doesn't set a walk's Max Speed")
    func weakSignal() throws {
        let scattered = stride(from: 308.0, through: 392, by: 7).enumerated().map { index, seconds in
            Self.fix(
                along: Self.pace * seconds,
                at: seconds,
                aside: index.isMultiple(of: 2) ? 25 : -25,
                accuracy: 35
            )
        }
        let delivered = Self.walking(from: 0, through: 301) + scattered + Self.walking(from: 399, through: 700)
        let kept = Self.kept(of: delivered)
        #expect(kept.count == delivered.count, "the recorder has to keep every fix, or this is not the walk it saves")

        let speed = try Self.savedMaxSpeed(of: kept)
        #expect(speed.segment > 7, "the saved route has to hold the segments that used to be the figure")
        #expect(speed.shown >= Self.pace - 0.05)
        #expect(speed.shown < 1.8)
    }

    /// The receiver finds the hiker again: one fix 15 m further up the trail
    /// than the one two seconds before it, and then the walk as it was.
    @Test("one fix in the wrong place doesn't set a walk's Max Speed")
    func oneMisplacedFix() throws {
        let delivered = Self.walking(from: 0, through: 294)
            + [Self.fix(along: Self.pace * 294 + 15, at: 296)]
            + Self.walking(from: 301, through: 700)
        let kept = Self.kept(of: delivered)
        #expect(kept.contains { $0.timestamp == Self.start.addingTimeInterval(296) })

        let speed = try Self.savedMaxSpeed(of: kept)
        #expect(speed.segment.isApproximatelyEqual(to: 7.5, absoluteTolerance: 0.05))
        #expect(speed.shown.isApproximatelyEqual(to: Self.pace, absoluteTolerance: 0.05))
    }

    /// The other way one fix is wrong: 50 m to the side of the trail, with
    /// the fixes before and after it where they should be. Both legs at it
    /// are 7.3 m/s, under the ceiling, so the recorder keeps it. It is
    /// further from the fix half a minute before it and from the one half a
    /// minute after, which is why two stretches in a row were not enough to
    /// bear a speed out: both read 7.2 km/h.
    @Test("one fix off to the side doesn't set a walk's Max Speed")
    func oneFixAside() throws {
        let delivered = Self.walking(from: 0, through: 294)
            + [Self.fix(along: Self.pace * 301, at: 301, aside: 50, accuracy: 35)]
            + Self.walking(from: 308, through: 700)
        let kept = Self.kept(of: delivered)
        #expect(kept.count == delivered.count, "the recorder has to keep every fix, or this is not the walk it saves")

        let speed = try Self.savedMaxSpeed(of: kept)
        #expect(speed.segment > 7, "the saved route has to hold the segments that used to be the figure")
        #expect(speed.shown.isApproximatelyEqual(to: Self.pace, absoluteTolerance: 0.05))
    }
}

// swiftlint:enable no_magic_numbers
