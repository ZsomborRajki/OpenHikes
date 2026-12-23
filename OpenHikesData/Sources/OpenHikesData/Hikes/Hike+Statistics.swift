//
//  Hike+Statistics.swift
//  OpenHikesData
//
//  Derived statistics computed from a Hike's route points.
//

import CoreLocation
import DequeModule
import Foundation
import OpenHikesShared

/// How much of a route's clock the hiker spent moving, as opposed to standing
/// at a viewpoint or eating lunch.
///
/// Read from timestamps and coordinates alone, so that a recorded hike and an
/// imported GPX are measured by one rule. A window of
/// ``MovementThresholds/stationaryInterval`` with less than
/// ``MovementThresholds/stationaryNetDisplacement`` of net displacement across
/// it is somebody standing still.
///
/// **Time counts as moving until a window shows otherwise**, and one shorter
/// than the interval shows nothing. Guessing "stopped" would overstate the
/// moving average, which is the flattering figure; this way the worst it does
/// is come out at the elapsed average.
nonisolated public struct MovingTimeAccumulator: Sendable {
    /// The slowest a hiker can be going and still be walking, in metres per
    /// second.
    public static let stillnessRate =
        MovementThresholds.stationaryNetDisplacement
            / MovementThresholds.stationaryInterval

    private struct Sample {
        let timestamp: Date
        let coordinate: CLLocationCoordinate2D
    }

    /// The trailing window, trimmed so its first element is the newest sample
    /// that is still a full interval behind the latest one.
    private var window: Deque<Sample> = []
    private var previous: Sample?

    public private(set) var seconds: TimeInterval = 0

    /// A sample that does not advance the clock is dropped whole: not measured,
    /// and not the reference the next one measures against. Measured from, a
    /// stamp out of order would book the next stretch longer than it took.
    public mutating func record(_ point: RouteCoordinate) {
        // The leg a pause opened is neither moving nor stopped
        // (``RouteBoundary``). Only the reference is dropped: the point is
        // still recorded, because the walk after the pause is measured from it.
        if point.isPauseBoundary {
            resetSegment()
        }
        guard let timestamp = point.timestamp else { return }
        let elapsed = previous.map { timestamp.timeIntervalSince($0.timestamp) }
        guard elapsed.map({ $0 > 0 }) ?? true else { return }
        let sample = Sample(timestamp: timestamp, coordinate: point.clCoordinate)
        previous = sample
        window.append(sample)
        trim(newest: timestamp)
        guard let elapsed, isMoving(at: sample) else { return }
        seconds += elapsed
    }

    /// Forgets the samples before a boundary the clock must not cross, keeping
    /// the seconds already counted.
    public mutating func resetSegment() {
        window.removeAll(keepingCapacity: true)
        previous = nil
    }

    private mutating func trim(newest: Date) {
        while window.count > 1,
              newest.timeIntervalSince(window[1].timestamp)
                >= MovementThresholds.stationaryInterval {
            window.removeFirst()
        }
    }

    private func isMoving(at sample: Sample) -> Bool {
        guard let anchor = window.first else { return true }
        let span = sample.timestamp.timeIntervalSince(anchor.timestamp)
        // Net displacement, not distance walked: a hiker who wanders round a
        // bench for four minutes has covered ground and gone nowhere.
        guard span >= MovementThresholds.stationaryInterval else { return true }
        let net = RouteGeometry.distanceMeters(
            from: anchor.coordinate,
            to: sample.coordinate
        )
        return net >= Self.stillnessRate * span
    }

    public init() {
        // Everything starts empty; see the stored defaults above.
    }
}

/// What a route's elevations add up to, in the shape the widget snapshot
/// carries them.
nonisolated public struct RouteElevationSummary: Sendable, Equatable {
    public var lowMeters: Double?
    public var highMeters: Double?
    public var gainMeters: Double?
    public var lossMeters: Double?

    public init(_ accumulator: ElevationAccumulator) {
        lowMeters = accumulator.minimumMeters
        highMeters = accumulator.maximumMeters
        gainMeters = accumulator.hasChange ? accumulator.gainMeters : nil
        lossMeters = accumulator.hasChange ? accumulator.lossMeters : nil
    }
}

nonisolated public struct HikeRouteStatistics: Sendable {
    public let pointCount: Int
    public let startDate: Date?
    public let endDate: Date?
    public let duration: TimeInterval?
    /// The part of ``duration`` the hiker spent moving
    /// (``MovingTimeAccumulator``). `nil` when the route carries no clock, or
    /// when every window in it was a stop.
    public let movingDuration: TimeInterval?
    public let elevation: RouteElevationSummary
    /// Distance over the whole clock, stops included, and not to be redefined:
    /// it is what every hike already saved reports. The distance is the part of
    /// the route the clock covers, less than all of it for a GPX whose stamps
    /// start late or stop early: see ``TimedCoverage``.
    public let averageMetersPerSecond: Double?
    /// The same distance over ``movingDuration`` instead, so never less than
    /// ``averageMetersPerSecond``.
    public let movingAverageMetersPerSecond: Double?
    /// The fastest pace held for a minute and a half, or `nil` for a route with
    /// no stretch to measure it over. It can read under
    /// ``averageMetersPerSecond``: ``SustainedSpeedAccumulator`` says why.
    public let maxMetersPerSecond: Double?
    /// The part of the route that was inferred (``RouteProvenance``), or `nil`
    /// when all of it was measured.
    public let inferredMeters: Double?

    /// Takes the route one point at a time, so that ``RouteProfile``, which
    /// works out every leg's length for its own index, can produce these
    /// statistics in the same pass.
    public struct Builder {
        private let distanceMeters: Double
        private var pointCount = 0
        private var coverage = TimedCoverage()
        private var elevation = ElevationAccumulator()
        private var movingTime = MovingTimeAccumulator()
        private var sustainedSpeed = SustainedSpeedAccumulator()
        private var inferredMeters = 0.0

        public init(distanceMeters: Double) {
            self.distanceMeters = distanceMeters
        }

        /// - Parameter segmentMeters: the length of the leg arriving at
        ///   `point`, as ``RouteCoordinate/legMeters(from:)`` gives it, and 0
        ///   for the first point.
        public mutating func consume(_ point: RouteCoordinate, segmentMeters: Double) {
            pointCount += 1
            coverage.record(point.timestamp, legMeters: segmentMeters)
            elevation.record(point)
            movingTime.record(point)
            sustainedSpeed.record(point)
            if point.isInferred { inferredMeters += segmentMeters }
        }

        public consuming func finish() -> HikeRouteStatistics {
            let elapsedSeconds = HikeRouteStatistics.clock(
                from: coverage.firstTimestamp,
                to: coverage.lastTimestamp
            )
            // Never longer than the elapsed clock: a route whose last timestamp
            // precedes its own high-water mark ends earlier than it walked.
            let movingSeconds = elapsedSeconds.flatMap { elapsed in
                let moving = min(movingTime.seconds, elapsed)
                return moving > 0 ? moving : nil
            }
            // One distance through both clocks, or the two averages would
            // disagree about how far the hiker went.
            let timedDistanceMeters = distanceMeters * coverage.fraction
            return HikeRouteStatistics(
                pointCount: pointCount,
                startDate: coverage.firstTimestamp,
                endDate: coverage.lastTimestamp,
                duration: elapsedSeconds,
                movingDuration: movingSeconds,
                elevation: RouteElevationSummary(elevation),
                averageMetersPerSecond: elapsedSeconds.map { timedDistanceMeters / $0 },
                movingAverageMetersPerSecond: movingSeconds.map { timedDistanceMeters / $0 },
                maxMetersPerSecond: sustainedSpeed.metersPerSecond,
                inferredMeters: inferredMeters > 0 ? inferredMeters : nil
            )
        }
    }

    /// ``duration`` without walking the whole route, for
    /// ``Hike/durationSeconds``: one rule for the stored figure and the one a
    /// hike's screen works out.
    public static func duration(of route: [RouteCoordinate]) -> TimeInterval? {
        clock(
            from: route.first { $0.timestamp != nil }?.timestamp,
            to: route.last { $0.timestamp != nil }?.timestamp
        )
    }

    /// The time from the first stamp to the last, or `nil` unless the clock
    /// actually ran forward between them.
    private static func clock(from first: Date?, to last: Date?) -> TimeInterval? {
        guard let first, let last, last > first else { return nil }
        return last.timeIntervalSince(first)
    }
}

nonisolated public extension HikeRouteStatistics {
    /// Walks `route` on its own, for a caller with nothing else to walk it for.
    init(distanceMeters: Double, route: [RouteCoordinate]) {
        var builder = Builder(distanceMeters: distanceMeters)
        var previous: RouteCoordinate?
        for point in route {
            builder.consume(point, segmentMeters: previous.map(point.legMeters(from:)) ?? 0)
            previous = point
        }
        self = builder.finish()
    }
}

public extension Hike {
    var pointCount: Int { route.count }
}
