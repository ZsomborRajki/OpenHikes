//
//  Hike+Statistics.swift
//  OpenHikes
//
//  Derived statistics computed from a Hike's route points.
//

import CoreLocation
import DequeModule
import Foundation
import OpenHikesShared

/// How much of a route's clock the hiker spent moving, as opposed to standing
/// at a viewpoint, eating lunch, or waiting out a shower.
///
/// Derived from timestamps and coordinates alone, deliberately. The recording
/// pipeline knows a great deal more than that — Core Motion's verdict reaches
/// ``RecordingPointFlags/motionStationary``, and the live accumulator reads it
/// — but none of it survives into ``RouteCoordinate``, which carries a
/// position, a height, a time and two enums. So a recorded hike arrives here
/// knowing exactly what an imported GPX knows, and the alternative — a moving
/// average that exists for hikes this app recorded and is absent for the ones
/// the hiker brought with them — would be a worse answer than one rule that
/// works on both.
///
/// The rule itself is not a new one. ``RecordingDistanceAccumulator`` already
/// decides when a hiker has stopped, and does it exactly this way: a window
/// of ``RecordingDistanceAccumulator/stationaryInterval`` with less than
/// ``RecordingDistanceAccumulator/stationaryNetDisplacement`` of net
/// displacement across it is somebody standing still rather than somebody
/// walking. Those two constants are shared rather than copied, so the two
/// readings cannot drift. ``RecordingFixPolicy`` arrives at the same rate
/// independently — five metres inside ten seconds is the smallest movement it
/// will accept a fix for — which is some corroboration that half a metre per
/// second is where this app already draws the line.
///
/// The bias is deliberate and runs one way: **time counts as moving until the
/// window proves otherwise.** A window shorter than the interval has not seen
/// enough to judge, and says so by saying nothing. That costs accuracy on a
/// slow scramble, where a hiker genuinely under half a metre per second is
/// booked as stopped; the alternative bias costs much more, because a rule
/// that guesses "stopped" understates moving time and therefore *overstates*
/// the moving average — and the whole reason for a second row is that it is
/// the more flattering number. A flattering number that was guessed is worse
/// than no second row at all. Presuming movement means the failure mode is to
/// converge on the elapsed average, which is a number the app already stands
/// behind.
nonisolated public struct MovingTimeAccumulator: Sendable {
    /// The slowest a hiker can be going and still be walking, in metres per
    /// second, taken from the pair of constants above rather than declared.
    public static let stillnessRate =
        MovementThresholds.stationaryNetDisplacement
            / MovementThresholds.stationaryInterval

    private struct Sample {
        let timestamp: Date
        let coordinate: CLLocationCoordinate2D
    }

    /// The trailing window, trimmed so its first element is the newest sample
    /// that is still a full interval behind the latest one. Bounded by the
    /// window's length rather than the route's, so a 20,000-point import holds
    /// thirty-odd samples here, not twenty thousand.
    private var window: Deque<Sample> = []
    private var previous: Sample?

    public private(set) var seconds: TimeInterval = 0

    /// A sample that does not advance the clock is dropped whole — it is not
    /// measured, and it does not become the reference the next one measures
    /// against.
    ///
    /// The second half is the one that matters. A GPX with a timestamp out of
    /// order used to be rejected as an interval and accepted as a reference,
    /// so the sample after it was measured from the wrong place: `0, 100, 50,
    /// 200` booked 100 seconds and then another 150, which is 250 seconds of
    /// walking inside a 200-second hike. Holding the reference where it was
    /// makes that last interval the 100 seconds it really is, and keeps the
    /// window in the order ``trim(newest:)`` assumes it is in.
    public mutating func record(_ point: RouteCoordinate) {
        // A pause is not a stop this rule has to judge — the hiker declared
        // it. Neither the span it opened nor the displacement across it says
        // anything about walking, so the leg arriving here is dropped whole.
        // Without this a hiker who paused at the trailhead, drove to the next
        // one and resumed is credited with the whole drive as moving time,
        // because the rule sees only a long span and a large displacement and
        // calls that walking.
        //
        // Dropping the reference is the whole of it, and the point then falls
        // through to be recorded like any other. It is where the walking
        // starts again, so it has to become the baseline the next interval is
        // measured from — returning here instead would drop that interval too,
        // which is a second on a 1 Hz recording and minutes on a sparse
        // imported GPX.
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

    /// Forgets what came before, keeping what has already been counted.
    ///
    /// Every measurement here is made *between* two samples, so a boundary the
    /// clock must not cross is expressed by dropping the reference and the
    /// window rather than by starting a new accumulator: the seconds already
    /// booked belong to the same walk and are still owed to the hiker.
    ///
    /// It drops the past and nothing else. The point that crosses the boundary
    /// is still recorded, and becomes the reference on the far side of it.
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
        // Net displacement, not distance walked: a hiker who spends four
        // minutes wandering ten metres around a bench has covered ground and
        // gone nowhere, which is the case this exists to catch.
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
    /// The part of ``duration`` the hiker spent moving — see
    /// ``MovingTimeAccumulator``. `nil` when the route carries no clock, and
    /// also when the rule was able to judge every window in it and called them
    /// all stops, which is what a stationary recording's own sparse fixes look
    /// like.
    public let movingDuration: TimeInterval?
    public let elevation: RouteElevationSummary
    /// Distance over the whole clock, lunch and all. Kept exactly as it was:
    /// it is what every hike this app has already saved reports, and quietly
    /// redefining it would rewrite the history of walks nobody re-recorded.
    ///
    /// The distance is the part of the route the clock actually covers — all
    /// of it for a route stamped throughout, less for a GPX whose stamps start
    /// late or stop early. See ``Builder/timedDistanceFraction``.
    public let averageMetersPerSecond: Double?
    /// The same distance over ``movingDuration`` instead. Always at least
    /// ``averageMetersPerSecond``, and equal to it for a walk with no stop
    /// long enough to see.
    public let movingAverageMetersPerSecond: Double?
    /// The fastest the route was walked for a minute and a half, or `nil`
    /// for a route with no stretch to measure it over. It is not held to
    /// ``averageMetersPerSecond``, and can read under it: see
    /// ``SustainedSpeedAccumulator``, which says why.
    public let maxMetersPerSecond: Double?
    /// The part of the route that was reasoned about rather than measured, or
    /// `nil` when every segment came from a fix. See ``RouteProvenance``.
    public let inferredMeters: Double?

    /// Takes the route one point at a time, so a caller that is already
    /// walking it can produce these statistics from that same pass:
    /// ``RouteProfile`` works out every leg's length for its own index, which
    /// is the expensive part.
    public struct Builder {
        private let distanceMeters: Double
        private var pointCount = 0
        private var firstTimestamp: Date?
        private var lastTimestamp: Date?
        private var elevation = ElevationAccumulator()
        private var movingTime = MovingTimeAccumulator()
        private var sustainedSpeed = SustainedSpeedAccumulator()
        private var inferredMeters = 0.0
        private var walkedMeters = 0.0
        private var timedMeters = 0.0
        /// Metres walked since the last stamped point, held until a later
        /// stamp claims them. Whatever is left here when the route ends is
        /// the untimed tail, and is never claimed.
        private var pendingMeters = 0.0

        /// The share of the walked length that lies between the first and the
        /// last stamped point — the only stretch ``duration`` is a clock for.
        ///
        /// A partly stamped GPX otherwise divides a whole route by part of a
        /// walk: ten kilometres with a clock on the last two report the speed
        /// of a runner. Cutting the distance by this keeps the numerator and
        /// the denominator describing the same ground.
        ///
        /// It is exactly 1 — and so exactly the number this app has always
        /// reported — for a route stamped throughout, and also for one that
        /// loses its stamps only in the middle, where the elapsed clock spans
        /// the gap regardless.
        private var timedDistanceFraction: Double {
            guard walkedMeters > 0 else { return 1 }
            return min(timedMeters / walkedMeters, 1)
        }

        public init(distanceMeters: Double) {
            self.distanceMeters = distanceMeters
        }

        /// - Parameter segmentMeters: the length of the leg arriving at
        ///   `point`, as ``RouteCoordinate/legMeters(from:)`` gives it, and 0
        ///   for the first point, which arrives from nowhere.
        public mutating func consume(_ point: RouteCoordinate, segmentMeters: Double) {
            pointCount += 1
            record(point.timestamp, segmentMeters: segmentMeters)
            elevation.record(point)
            movingTime.record(point)
            sustainedSpeed.record(point)
            if point.isInferred { inferredMeters += segmentMeters }
        }

        /// Books the segment against the walked length, and against the timed
        /// length once the clock has reached it.
        ///
        /// Metres between two stamped points count even when the points
        /// between them carry no stamp — the elapsed clock spans them either
        /// way — so they wait in `pendingMeters` for the next stamp to claim
        /// them. Metres before the first stamp are never pending, the segment
        /// arriving at it included, and the ones after the last stamp are
        /// pending forever, which is how a leading and a trailing untimed
        /// stretch both fall out of the total.
        private mutating func record(_ timestamp: Date?, segmentMeters: Double) {
            walkedMeters += segmentMeters
            if firstTimestamp != nil { pendingMeters += segmentMeters }
            guard let timestamp else { return }
            timedMeters += pendingMeters
            pendingMeters = 0
            firstTimestamp = firstTimestamp ?? timestamp
            lastTimestamp = timestamp
        }

        public consuming func finish() -> HikeRouteStatistics {
            let elapsedSeconds = HikeRouteStatistics.clock(from: firstTimestamp, to: lastTimestamp)
            // Moving time is a part of the elapsed clock, so it is reported
            // only alongside one and never longer than one. The accumulator
            // refuses to measure backwards, but a route whose last timestamp
            // precedes its own high-water mark still ends earlier than it
            // walked, and the row would otherwise claim more movement than the
            // hike lasted.
            let movingSeconds = elapsedSeconds.flatMap { elapsed in
                let moving = min(movingTime.seconds, elapsed)
                return moving > 0 ? moving : nil
            }
            // One distance through both clocks, the part of it they cover,
            // rather than the metres the moving windows happened to contain: a
            // hiker who found the two rows disagreeing about how far they went
            // would be right to stop believing either.
            let timedDistanceMeters = distanceMeters * timedDistanceFraction
            return HikeRouteStatistics(
                pointCount: pointCount,
                startDate: firstTimestamp,
                endDate: lastTimestamp,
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

    /// ``duration`` without the walk: the first stamped point and the last
    /// are found by a search in from each end, which for a recording stops at
    /// once. What ``Hike/durationSeconds`` stores, so the stored figure and
    /// the one a hike's detail screen works out follow one rule.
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
    /// Walks `route` on its own, computing the per-segment distances it needs.
    ///
    /// The hike detail path goes through ``Builder`` instead, driven by the
    /// walk ``RouteProfile`` performs anyway; this is for callers with nothing
    /// else to walk for. Its legs are measured by the same rule —
    /// ``RouteCoordinate/legMeters(from:)``, which gives a paused leg no
    /// length — so the two paths agree.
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

    /// Walks the route and derives every statistic — duration, gain and loss,
    /// the two speeds — from scratch, on the calling thread, on every read.
    ///
    /// The app's own numbers do not come through here: ``HikeDetailPreparation``
    /// drives ``HikeRouteStatistics/Builder`` off the main thread from the walk
    /// ``RouteProfile`` performs anyway. Don't read this from a SwiftUI body,
    /// and don't add per-stat wrappers around it — each one would repeat the
    /// walk.
    var routeStatistics: HikeRouteStatistics {
        HikeRouteStatistics(distanceMeters: distanceMeters, route: route)
    }
}
