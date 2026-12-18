//
//  SustainedSpeedAccumulator.swift
//  OpenHikesData
//
//  The fastest a route was walked: a hike's Max Speed.
//
//  It used to be the fastest single segment under the on-foot ceiling, and a
//  segment is two fixes. A route says where each was and when, never how far
//  off, and a receiver that is ten metres out is a segment that is ten metres
//  out, over however few seconds the fixes were apart. So the figure was the
//  walk's worst fix, not its best minute. Ordinary walks read 27 km/h, a hair
//  under the ceiling, and the stretches that set it were the ones with a weak
//  signal: a run of fixes each inside the recorder's accuracy filter and each
//  somewhere else, or the first fix after a silence landing 15 m from the
//  last. A gap the matcher bridged was clocked evenly along a line nobody
//  recorded, and counted too.
//
//  Measured over simulated two-hour walks at a steady 4.7 km/h (a 1 Hz
//  position with correlated error, through the recorder's distance filter and
//  ``RecordingFixPolicy``'s rules, twenty seeds each, mean and worst):
//
//      walk                        fastest segment   this rule
//      4 m error                     10.5 / 12.3     5.4 / 5.6
//      8 m error                     21.6 / 27.3     6.3 / 6.9
//      two 90 s stretches at 18 m    28.3 / 28.8     6.6 / 7.9
//      ten minutes at 18 m           28.7 / 28.8     8.2 / 9.6
//      a minute's jog at 10.8 km/h   14.6 / 18.1    10.0 / 10.9
//
//  The error is a guess at a phone's and not a recording of one, so the
//  half minute below is a first figure. A real walk that reads wrong is the
//  evidence to change it by, and `SustainedSpeedTests` takes the stretch
//  that argued for the change.
//
//  The rule has three parts, and each is there for one of those rows.
//
//  **End to end, never along the line.** A window's speed is the distance
//  between its first fix and its last over the time between them. Summed
//  along the line, every fix's error is walked to and walked back from, and
//  a weak stretch read 22 km/h over half a minute as it did over a segment.
//  End to end, only the two ends' errors count, once each.
//  ``MovingTimeAccumulator`` reads a stop the same way and for the same
//  reason.
//
//  **Over half a minute.** ``MovementThresholds/sustainedSpeedInterval``: a
//  window runs back from a fix to the latest one at least that far behind
//  it, so it is as long as the fixes allow and never shorter. Twenty seconds
//  left a weak stretch at 9 to 10 km/h. Forty-five lost the jog, and read a
//  trail that turns every 40 m at half the pace it was walked at.
//
//  **Held twice in a row.** The fastest of a great many measurements is the
//  one whose errors happened to add up, so one window is not believed: the
//  speed counted is the slower of two windows back to back. They share one
//  fix, and that fix cannot make both faster by being wrong along the trail,
//  because what it adds to one it takes from the other. A single
//  half-minute window read a weak stretch at 11 to 12 km/h. One whole minute
//  measured end to end is as steady, and reads a hairpin as standing still:
//  two halves that meet at the turn each keep the pace they were walked at.
//
//  What it costs is a burst. Half a minute at a run reads as about what the
//  minute around it was. Two fixes cannot tell a sprint from an error, and a
//  walk's fastest *minute* is a number a hiker can check against their legs.
//

import CoreLocation
import DequeModule
import Foundation

nonisolated public struct SustainedSpeedAccumulator: Sendable {
    private struct Sample {
        let timestamp: Date
        let coordinate: CLLocationCoordinate2D
        /// The speed of the window that ends at this fix. `nil` where none
        /// does, the walk behind it being too short, and where the window is
        /// faster than anyone walks.
        let windowSpeed: Double?
    }

    /// The fixes a window can still start at: the first is the latest one a
    /// full interval behind the newest, where there is one. Bounded by the
    /// interval and not the route, as ``MovingTimeAccumulator``'s is.
    private var window: Deque<Sample> = []

    private var fastest = 0.0

    /// The fastest speed two windows in a row both reached, in metres per
    /// second. `nil` for a route that never held one: no clock, less than
    /// two windows of it between pauses, or nothing but standing still.
    public var metersPerSecond: Double? {
        fastest > 0 ? fastest : nil
    }

    public mutating func record(_ point: RouteCoordinate) {
        // A paused leg is not a walk (``RouteBoundary``), and a stretch
        // nobody recorded is not a measurement (``RouteProvenance``): its
        // points are placed along a line the matcher or the hiker drew, and
        // clocked evenly across the silence. No window crosses either.
        //
        // Dropping what came before is the whole of it. The point is then a
        // sample like any other, because the last point of such a stretch is
        // the fix that ended it, and the walk after it is measured from
        // there. The points before that one are dropped in their turn.
        if point.isPauseBoundary || point.isInferred {
            window.removeAll(keepingCapacity: true)
        }
        // A point with no time says where the trail went and not when. One
        // whose clock does not advance is passed over whole, as
        // ``MovingTimeAccumulator/record(_:)`` passes it over: measured
        // from, it puts the next stretch into less time than it took.
        guard let timestamp = point.timestamp else { return }
        if let latest = window.last, timestamp <= latest.timestamp { return }

        trim(newest: timestamp)
        let speed = windowSpeed(endingAt: point.clCoordinate, timestamp: timestamp)
        if let speed, let before = window.first?.windowSpeed {
            fastest = max(fastest, min(speed, before))
        }
        window.append(Sample(timestamp: timestamp, coordinate: point.clCoordinate, windowSpeed: speed))
    }

    /// Leaves the window starting at the latest fix a full interval behind
    /// `newest`. With none that far back, everything is kept.
    private mutating func trim(newest: Date) {
        while window.count > 1,
              newest.timeIntervalSince(window[1].timestamp)
                >= MovementThresholds.sustainedSpeedInterval {
            window.removeFirst()
        }
    }

    /// The speed from the window's first fix to a fix at `coordinate`, or
    /// `nil` where that is less than a full interval, or no walking speed.
    ///
    /// A window past the ceiling is left out and not capped, for the reason
    /// a segment past it always was: the ceiling is no measurement, and a
    /// chairlift is not the walk's speed.
    private func windowSpeed(
        endingAt coordinate: CLLocationCoordinate2D,
        timestamp: Date
    ) -> Double? {
        guard let anchor = window.first else { return nil }
        let span = timestamp.timeIntervalSince(anchor.timestamp)
        guard span >= MovementThresholds.sustainedSpeedInterval else { return nil }
        let speed = RouteGeometry.distanceMeters(from: anchor.coordinate, to: coordinate) / span
        return speed <= MovementThresholds.maximumOnFootSpeed ? speed : nil
    }

    public init() {
        // Everything starts empty; see the stored defaults above.
    }
}
