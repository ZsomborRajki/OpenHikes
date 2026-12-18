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
//  walk's worst fix, not its best stretch. Ordinary walks read 27 km/h, a
//  hair under the ceiling, and the stretches that set it were the ones with a
//  weak signal: a run of fixes each inside the recorder's accuracy filter and
//  each somewhere else, or the first fix after a silence landing 15 m from
//  the last. A gap the matcher bridged was clocked evenly along a line nobody
//  recorded, and counted too.
//
//  Measured over simulated two-hour walks at a steady 4.7 km/h (a 1 Hz
//  position with correlated error, through the recorder's distance filter and
//  ``RecordingFixPolicy``'s rules, twenty seeds each, mean and worst):
//
//      walk                              fastest segment   this rule
//      4 m error                           10.5 / 12.3     5.1 / 5.3
//      8 m error                           21.6 / 27.3     5.6 / 6.1
//      two 90 s stretches at 18 m          28.3 / 28.8     5.5 / 7.0
//      ten minutes at 18 m                 28.7 / 28.8     6.8 / 8.4
//      a fix 40 m aside every ten minutes  25.5 / 28.7     5.4 / 5.7
//      two minutes' jog at 10.8 km/h       15.4 / 19.1    10.7 / 11.1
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
//  a weak stretch read 23 to 24 km/h over half a minute as it did over a
//  segment. End to end, only the two ends' errors count, once each.
//  ``MovingTimeAccumulator`` reads a stop the same way and for the same
//  reason.
//
//  **Over half a minute.** ``MovementThresholds/sustainedSpeedInterval``: a
//  window runs back from a fix to the latest one at least that far behind
//  it, so it is as long as the fixes allow and never shorter. Twenty seconds
//  read ten minutes of weak signal at 8.6 km/h, and 12.3 at worst.
//  Forty-five read a trail that turns every 40 m at 2.0 km/h.
//
//  **Held three times in a row.** The fastest of a great many measurements
//  is the one whose errors happened to add up, so one window is not
//  believed, and neither are two: the speed counted is the slowest of three
//  windows back to back. A fix is an end of two of them at most, so one fix
//  in the wrong place, whichever way it is wrong, leaves a window measured
//  without it. One window read a weak stretch at 11 to 12 km/h. Two read it
//  at 6.5 to 8.2, and read a fix thrown to one side as 6.5: a fix beside the
//  trail is further from both the fixes it is measured against. A minute
//  and a half measured end to end as one window reads a hairpin as standing
//  still, where windows that meet at the turn each keep the pace they were
//  walked at.
//
//  No window crosses what was not a walk: a pause, a stretch nobody
//  recorded, or a leg faster than anyone moves on foot.
//
//  **It reads low before it reads high**, and that is the side it is meant
//  to be wrong on. A pace has to be kept up for a minute and a half: a
//  minute's jog at 10.8 km/h reads 7.0. A path that doubles back inside a
//  window reads slower there than it was walked. So a route that is mostly
//  such a path, or one with a handful of stamped points, can show a Max
//  Speed under its own average. The average is not used as a floor under
//  it: it is taken along the line, and over every leg, so it brings back
//  the bridged gap and the chairlift this leaves out.
//

import CoreLocation
import DequeModule
import Foundation

nonisolated public struct SustainedSpeedAccumulator: Sendable {
    private struct Sample {
        let timestamp: Date
        let coordinate: CLLocationCoordinate2D
        /// The speed of the window that ends at this fix. `nil` where none
        /// does, the walk behind it being too short.
        let windowSpeed: Double?
        /// The slower of that window and the one that ends where it begins.
        /// `nil` where there are not two in a row.
        let pairSpeed: Double?
    }

    /// The fixes a window can still start at: the first is the latest one a
    /// full interval behind the newest, where there is one. Bounded by the
    /// interval and not the route, as ``MovingTimeAccumulator``'s is.
    private var window: Deque<Sample> = []

    private var fastest = 0.0

    /// The fastest speed three windows in a row all reached, in metres per
    /// second. `nil` for a route that never held one: no clock, less than
    /// three windows of walking in one piece, or nothing but standing still.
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
        let coordinate = point.clCoordinate
        if let latest = window.last {
            let elapsed = timestamp.timeIntervalSince(latest.timestamp)
            guard elapsed > 0 else { return }
            // Nor does a window cross a leg faster than anyone moves on
            // foot. The leg is asked and not the window, because a window is
            // measured end to end: a lift or a drive that turns a corner
            // inside one comes out under the ceiling, and a route with
            // nothing in it but such legs would have a walking speed. With
            // every leg in a window under the ceiling, the window is.
            let meters = RouteGeometry.distanceMeters(from: latest.coordinate, to: coordinate)
            if meters > MovementThresholds.maximumOnFootSpeed * elapsed {
                window.removeAll(keepingCapacity: true)
            }
        }

        trim(newest: timestamp)
        let speed = windowSpeed(endingAt: coordinate, timestamp: timestamp)
        let before = window.first
        if let speed, let earlier = before?.pairSpeed {
            fastest = max(fastest, min(speed, earlier))
        }
        window.append(Sample(
            timestamp: timestamp,
            coordinate: coordinate,
            windowSpeed: speed,
            pairSpeed: speed.flatMap { speed in before?.windowSpeed.map { min(speed, $0) } }
        ))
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
    /// `nil` where that is less than a full interval.
    private func windowSpeed(
        endingAt coordinate: CLLocationCoordinate2D,
        timestamp: Date
    ) -> Double? {
        guard let anchor = window.first else { return nil }
        let span = timestamp.timeIntervalSince(anchor.timestamp)
        guard span >= MovementThresholds.sustainedSpeedInterval else { return nil }
        return RouteGeometry.distanceMeters(from: anchor.coordinate, to: coordinate) / span
    }

    public init() {
        // Everything starts empty; see the stored defaults above.
    }
}
