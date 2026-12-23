//
//  RecordingDistanceAccumulator.swift
//  OpenHikes
//

import CoreLocation
import DequeModule
import Foundation
import OpenHikesData
import OpenHikesShared

/// The recording's running figures: distance, which takes back the GPS wander
/// of a hiker who stood still, and the climb, clocks and segments beside it.
///
/// They are kept together because every accepted point passes through
/// ``append(_:)`` exactly once, live and on the replay that rebuilds state
/// from the journal. A total kept anywhere else is wrong after a recovery.
nonisolated struct RecordingDistanceAccumulator: Sendable {
    private(set) var distanceMeters = 0.0
    /// Whether the hiker is standing still, by the rule that takes their
    /// wander back out of ``distanceMeters``.
    var isStationary: Bool { stationaryAnchor != nil }
    /// Time spent recording: the gaps between consecutive accepted points,
    /// without the one a pause opened.
    private(set) var recordedDuration = 0.0

    private var elevation = ElevationAccumulator()
    /// The last point handed in, whatever it was counted as.
    private var previous: RecordingPoint?
    private var movementWindowStart: RecordingPoint?
    private var movementWindowDistance = 0.0
    /// Where the hiker came to stand still, and `nil` while they are walking.
    private var stationaryAnchor: RecordingPoint?
    private var motionStationaryStartedAt: Date?
    /// Moving time, by the type a saved route's is measured with and fed the
    /// same points, so that the live figure is the saved one.
    private var movingTime = MovingTimeAccumulator()
    /// The trailing window the live speed is read off, oldest first: each
    /// fix's timestamp and the total distance after it.
    private var recentWindow: Deque<RecentSample> = []
    /// The segments the walk's pauses have cut it into so far.
    private(set) var segments = RecordingSegmentLedger()
    /// The legs the walk's pauses have opened, for reading the line's shape at
    /// Stop: ``RecordingTrace/recordedCoordinates`` is joined across them, and
    /// a pause can carry a hiker a long way.
    private(set) var pausedLegs: [RouteShape.PausedLeg] = []
    /// What ``hasWalkedLeg`` is read off.
    private var walkedLegs = TrailRuns.WalkedLegReading()

    private struct RecentSample {
        let timestamp: Date
        let distanceMeters: Double
    }

    /// ``MovementThresholds``' figures, never figures of their own:
    /// ``MovingTimeAccumulator`` reads the same two, and "standing still" has
    /// to mean one thing live and on the saved hike.
    static let stationaryInterval = MovementThresholds.stationaryInterval
    static let stationaryNetDisplacement = MovementThresholds.stationaryNetDisplacement
    private static let resumeDisplacement: CLLocationDistance = 20

    /// How far back ``recentSpeedMetersPerSecond`` looks. Accepted fixes can
    /// be ten seconds apart on open ground and a minute apart under trees, so
    /// a much shorter window would read as a speed that changes with the tree
    /// cover.
    static let recentSpeedWindow: TimeInterval = 300
    /// The shortest span that may be divided into a speed. Below it the two
    /// fixes that happen to be in the window decide the answer.
    static let minimumRecentSpeedSpan: TimeInterval = 60

    /// Distance over ``recordedDuration``, the clock the watch and a walk's
    /// share card divide by too. Not moving time, on purpose: see *Settled
    /// decisions* in AGENTS.md.
    var averageSpeedMetersPerSecond: Double? {
        recordedDuration > 0 ? distanceMeters / recordedDuration : nil
    }

    /// Seconds spent walking. Zero for a walk that has not started moving.
    var movingSeconds: TimeInterval {
        movingTime.seconds
    }

    /// Speed over the last ``recentSpeedWindow``, or `nil` until the window
    /// spans ``minimumRecentSpeedSpan``. Clamped at zero, because a retraction
    /// can leave the newest total below an earlier one.
    var recentSpeedMetersPerSecond: Double? {
        guard let anchor = recentWindow.first,
              let latest = recentWindow.last else { return nil }
        let span = latest.timestamp.timeIntervalSince(anchor.timestamp)
        guard span >= Self.minimumRecentSpeedSpan else { return nil }
        return max(0, latest.distanceMeters - anchor.distanceMeters) / span
    }

    /// Whether a leg of the walk so far was walked and not paused across:
    /// ``RecordingPreparation/hasWalkedLeg(_:)`` of the live figures, for
    /// ``RecordingStopStep``.
    var hasWalkedLeg: Bool { walkedLegs.hasWalkedLeg }

    /// Metres climbed so far, or `nil` until two points have carried a trusted
    /// altitude: see ``ElevationAccumulator/hasChange``.
    ///
    /// Never retracted: a stationary window is wander across the ground, and
    /// the climb may well have been made by legs. A resume ends the run being
    /// counted, because the lift or drive during a pause is no climb.
    var elevationGainMeters: Double? {
        elevation.hasChange ? elevation.gainMeters : nil
    }

    /// Metres descended so far, by the rule of ``elevationGainMeters``.
    var elevationLossMeters: Double? {
        elevation.hasChange ? elevation.lossMeters : nil
    }

    /// Feeds one accepted fix in.
    mutating func append(_ point: RecordingPoint) {
        // The speed window measures between points, so one kept over a pause
        // would count the pause as walking. ``movingTime`` drops the paused
        // leg itself, at the point's ``RouteBoundary``.
        if point.flags.contains(.resumed) {
            recentWindow.removeAll(keepingCapacity: true)
            if let previous {
                pausedLegs.append(RouteShape.PausedLeg(from: previous.coordinate, to: point.coordinate))
            }
        }
        walkedLegs.read(arrivingAcrossPause: point.flags.contains(.resumed))
        accumulate(point)
        movingTime.record(point.routeCoordinate)
        appendRecentSample(at: point.timestamp, distanceMeters: distanceMeters)
        segments.record(point, distanceMeters: distanceMeters)
    }

    /// Adds a sample and trims the window, keeping the newest one that is
    /// still a full ``recentSpeedWindow`` behind the latest: dropping it too
    /// would leave the span shorter than the window.
    private mutating func appendRecentSample(
        at timestamp: Date,
        distanceMeters: Double
    ) {
        // A journal replayed after a crash can carry a fix that does not
        // advance the clock, and as the anchor it would give a span running
        // backwards.
        if let latest = recentWindow.last,
           timestamp <= latest.timestamp { return }
        recentWindow.append(
            RecentSample(timestamp: timestamp, distanceMeters: distanceMeters)
        )
        while recentWindow.count > 1,
              timestamp.timeIntervalSince(recentWindow[1].timestamp)
                  >= Self.recentSpeedWindow {
            recentWindow.removeFirst()
        }
    }

    /// Counts the leg that ends at `point`, and moves ``previous`` on to it.
    private mutating func accumulate(_ point: RecordingPoint) {
        // Through the route point and not the flag, so that the live climb and
        // the saved one end their runs at a pause by one rule.
        elevation.record(point.routeCoordinate)
        // Before any return: a point that counts no leg still starts or ends
        // the time the motion sensors have called the hiker still.
        let beganMotionStationary = updateMotionStationaryStart(for: point)
        defer { previous = point }
        guard let previous, !point.flags.contains(.resumed) else {
            restartMovementWindow(at: point)
            return
        }
        recordedDuration += max(0, point.timestamp.timeIntervalSince(previous.timestamp))

        // Carried ground is never weighed for stillness, so it ends a stop
        // too, and counts from the point before it and not from the anchor.
        let isCarried = point.flags.contains(.carried)
        if let stationaryAnchor, !isCarried {
            let displacement = RouteGeometry.distanceMeters(
                from: stationaryAnchor.coordinate,
                to: point.coordinate
            )
            guard !point.flags.contains(.motionStationary),
                  displacement > Self.resumeDisplacement else { return }
            distanceMeters += displacement
            restartMovementWindow(at: point)
            return
        }

        let leg = RouteGeometry.distanceMeters(from: previous.coordinate, to: point.coordinate)
        distanceMeters += leg
        movementWindowDistance += leg
        if isCarried || beganMotionStationary {
            restartMovementWindow(at: point)
        } else {
            closeMovementWindow(at: point)
        }
    }

    /// Weighs what follows for stillness from `point` on, with the hiker
    /// walking.
    private mutating func restartMovementWindow(at point: RecordingPoint) {
        movementWindowStart = point
        movementWindowDistance = 0
        stationaryAnchor = nil
    }

    /// Once the window is long enough to judge, takes back the wander of one
    /// the hiker stood still through, or starts the next.
    private mutating func closeMovementWindow(at point: RecordingPoint) {
        guard let movementWindowStart,
              point.timestamp.timeIntervalSince(movementWindowStart.timestamp)
                >= Self.stationaryInterval else { return }

        let netDisplacement = RouteGeometry.distanceMeters(
            from: movementWindowStart.coordinate,
            to: point.coordinate
        )
        let motionConfirmsStationary = motionStationaryStartedAt.map { startedAt in
            point.timestamp.timeIntervalSince(startedAt) >= Self.stationaryInterval
        } ?? false
        guard netDisplacement < Self.stationaryNetDisplacement || motionConfirmsStationary else {
            restartMovementWindow(at: point)
            return
        }
        distanceMeters = max(0, distanceMeters - movementWindowDistance)
        movementWindowDistance = 0
        stationaryAnchor = movementWindowStart
    }

    /// Whether `point` is the first of a run the motion sensors call still.
    private mutating func updateMotionStationaryStart(
        for point: RecordingPoint
    ) -> Bool {
        if point.flags.contains(.motionStationary) {
            guard motionStationaryStartedAt == nil else { return false }
            motionStationaryStartedAt = point.timestamp
            return true
        }
        motionStationaryStartedAt = nil
        return false
    }
}
