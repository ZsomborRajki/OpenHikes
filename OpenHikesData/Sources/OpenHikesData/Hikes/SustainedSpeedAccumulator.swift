//
//  SustainedSpeedAccumulator.swift
//  OpenHikesData
//
//  The fastest a route was walked: a hike's Max Speed. Never its fastest leg,
//  which is its worst fix: ordinary walks read 27 km/h that way. Three rules
//  instead:
//
//  - **End to end, never along the line.** A window's speed is the distance
//    between its first fix and its last over the time between them, so only the
//    two ends' errors count.
//  - **Over half a minute** (``MovementThresholds/sustainedSpeedInterval``). In
//    simulated walks at 4.7 km/h, twenty seconds read ten minutes of weak
//    signal at 8.6 km/h where this reads 6.8, and forty-five read a trail that
//    turns every 40 m at 2.0.
//  - **Held three times in a row.** The speed counted is the slowest of three
//    windows back to back. A fix is an end of two of them at most, so one bad
//    fix always leaves a window measured without it. One window read a weak
//    stretch at 11 to 12 km/h, and two at 6.5 to 8.2. Not one window of a
//    minute and a half, which reads a hairpin as standing still.
//
//  The half minute is a first guess, made on a guessed GPS error. Change it by
//  a real walk that reads wrong, and give `SustainedSpeedTests` the stretch.
//

import CoreLocation
import DequeModule
import Foundation

nonisolated public struct SustainedSpeedAccumulator: Sendable {
    private struct Sample {
        let timestamp: Date
        let coordinate: CLLocationCoordinate2D
        /// The speed of the window that ends at this fix, or `nil` where the
        /// walk behind it is too short for one.
        let windowSpeed: Double?
        /// The slower of that window and the one that ends where it begins.
        let pairSpeed: Double?
    }

    /// The fixes a window can still start at: the first is the latest one a
    /// full interval behind the newest, where there is one.
    private var window: Deque<Sample> = []

    private var fastest = 0.0

    /// The fastest speed three windows in a row all reached, in metres per
    /// second. `nil` for a route that never held one.
    ///
    /// **It reads low on purpose.** A minute's jog at 10.8 km/h reads 7.0, and
    /// a path that doubles back inside a window reads slower than it was
    /// walked, so Max Speed can be under the route's own average. Do not use
    /// the average as a floor: it brings back the bridged gap and the
    /// chairlift.
    public var metersPerSecond: Double? {
        fastest > 0 ? fastest : nil
    }

    public mutating func record(_ point: RouteCoordinate) {
        // No window crosses a paused leg (``RouteBoundary``) or a stretch
        // nobody recorded (``RouteProvenance``), whose points are clocked
        // evenly along a drawn line. The point is then a sample like any other,
        // because the last one of such a stretch is the fix that ended it.
        if point.isPauseBoundary || point.isInferred {
            window.removeAll(keepingCapacity: true)
        }
        // A point whose clock does not advance is passed over whole, as
        // ``MovingTimeAccumulator/record(_:)`` does.
        guard let timestamp = point.timestamp else { return }
        let coordinate = point.clCoordinate
        if let latest = window.last {
            let elapsed = timestamp.timeIntervalSince(latest.timestamp)
            guard elapsed > 0 else { return }
            // The leg is asked and not the window: a lift or a drive that turns
            // a corner inside a window comes out under the ceiling end to end.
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
