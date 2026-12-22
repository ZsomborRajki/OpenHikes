//
//  RecordingDistanceAccumulator.swift
//  OpenHikes
//

import CoreLocation
import DequeModule
import Foundation
import OpenHikesData
import OpenHikesShared

/// Distance accumulation that can retract a short window of GPS wander when
/// the hiker has remained within one small area for long enough.
///
/// It also keeps the recording's running elevation totals. Not because climb
/// and distance belong together, but because this is the one place every
/// accepted point passes through exactly once — on the live path and on the
/// replay that rebuilds state from the journal — so a total kept here cannot
/// be left behind by a reset that only half the paths know about.
nonisolated struct RecordingDistanceAccumulator: Sendable {
    private(set) var distanceMeters = 0.0
    /// Whether the hiker is standing still, by the rule that takes their GPS
    /// wander back out of ``distanceMeters``.
    var isStationary: Bool { stationaryAnchor != nil }
    /// Time actually spent recording: the sum of the gaps between consecutive
    /// accepted points, minus the gap a pause opened. Averaging distance over
    /// wall-clock instead would let a long lunch stop drag the average speed
    /// down for a walk the recorder wasn't even watching.
    private(set) var recordedDuration = 0.0

    private var elevation = ElevationAccumulator()
    /// The last point handed in, whatever it was counted as.
    private var previous: RecordingPoint?
    private var movementWindowStart: RecordingPoint?
    private var movementWindowDistance = 0.0
    /// Where the hiker came to stand still, and `nil` while they are walking.
    private var stationaryAnchor: RecordingPoint?
    private var motionStationaryStartedAt: Date?
    /// Moving time, by the same rule a *saved* route is measured with.
    ///
    /// Deliberately `MovingTimeAccumulator` rather than a second subtraction
    /// off ``recordedDuration``: a hiker who watched "2h 10m moving" tick
    /// during the hike and then opens the saved hike to find "1h 58m" has
    /// been shown two numbers with one name, and neither is checkable. This
    /// is the same type the detail screen's figure comes from, fed the same
    /// points, so the live readout is a preview of the saved one rather than
    /// an independent estimate of it.
    private var movingTime = MovingTimeAccumulator()
    /// The trailing window the live speed is read off, oldest first: each
    /// entry is a fix's timestamp against the total distance as it stood
    /// after that fix. Bounded by ``recentSpeedWindow`` rather than by the
    /// length of the walk, so a six-hour hike holds a couple of dozen entries
    /// here rather than thousands.
    private var recentWindow: Deque<RecentSample> = []
    /// The segments the walk's pauses have cut it into so far — see
    /// ``RecordingSegmentLedger``.
    private(set) var segments = RecordingSegmentLedger()
    /// The legs the walk's pauses have opened so far, each from the last
    /// point before a pause to the first after it, for the shape the live
    /// line is read as at Stop — see ``RouteShape/PausedLeg``. The line it is
    /// read off, ``RecordingTrace/recordedCoordinates``, is joined across
    /// them, and a pause can carry a hiker a long way. One entry per pause,
    /// so a few dozen at the most.
    private(set) var pausedLegs: [RouteShape.PausedLeg] = []
    /// Whether the walk so far has a leg the save would keep — see
    /// ``hasWalkedLeg``.
    private var walkedLegs = TrailRuns.WalkedLegReading()

    private struct RecentSample {
        let timestamp: Date
        let distanceMeters: Double
    }

    /// How long a hiker has to stay inside one small area before the
    /// recording stops calling it walking, and how small that area is.
    ///
    /// Names for ``MovementThresholds``' figures, never figures of their own:
    /// ``MovingTimeAccumulator`` reads the same two, and "standing still" has
    /// to mean one thing live and on the saved hike.
    static let stationaryInterval = MovementThresholds.stationaryInterval
    static let stationaryNetDisplacement = MovementThresholds.stationaryNetDisplacement
    private static let resumeDisplacement: CLLocationDistance = 20

    /// How far back ``recentSpeedMetersPerSecond`` looks.
    ///
    /// Five minutes is the shortest window that survives the thing it is for.
    /// A live speed exists because the average stops moving — an hour in, a
    /// steep half-kilometre barely disturbs it — and the hiker wants to know
    /// what they are doing *now*. Any shorter and it is reporting GPS noise
    /// and the gaps between fixes rather than the walk: accepted fixes can be
    /// ten seconds apart on open ground and a minute apart under trees, so a
    /// one-minute window is two samples in the woods and thirty in a field,
    /// and would read as a speed that changes with the tree cover.
    static let recentSpeedWindow: TimeInterval = 300
    /// The shortest span that may be divided into a speed. Below it the answer
    /// is dominated by whichever two fixes happen to be in the window, so
    /// there is no figure rather than a jumpy one — which is also what the
    /// first minute of every walk gets.
    static let minimumRecentSpeedSpan: TimeInterval = 60

    /// Distance over ``recordedDuration``. The widget's chip and the Live
    /// Activity show this figure, and the watch and a walk's share card divide
    /// by the same clock. It is not moving time, on purpose: see *Settled
    /// decisions* in the repository instructions.
    var averageSpeedMetersPerSecond: Double? {
        recordedDuration > 0 ? distanceMeters / recordedDuration : nil
    }

    /// Seconds spent actually walking, as opposed to standing about with the
    /// recording running. Never `nil`: zero is the true answer for a walk that
    /// has not started moving, where distance-over-time has no answer at all.
    var movingSeconds: TimeInterval {
        movingTime.seconds
    }

    /// Speed over the last ``recentSpeedWindow``, or `nil` until the window
    /// spans ``minimumRecentSpeedSpan``.
    ///
    /// Clamped at zero because ``distanceMeters`` can be *retracted*: a
    /// stationary window hands back the wander it accumulated, which leaves
    /// the newest total below one taken minutes earlier. That is the intended
    /// behaviour of the retraction and reads correctly here as a speed of
    /// zero — the hiker really has gone nowhere — rather than as the negative
    /// speed the subtraction literally produces.
    var recentSpeedMetersPerSecond: Double? {
        guard let anchor = recentWindow.first,
              let latest = recentWindow.last else { return nil }
        let span = latest.timestamp.timeIntervalSince(anchor.timestamp)
        guard span >= Self.minimumRecentSpeedSpan else { return nil }
        return max(0, latest.distanceMeters - anchor.distanceMeters) / span
    }

    /// Whether a leg of the walk so far was walked rather than paused
    /// across, by the rule a recording is saved by
    /// (``RecordingPreparation/hasWalkedLeg(_:)``): what Stop asks of the
    /// live figures before it offers a name — see ``RecordingStopStep``.
    ///
    /// Kept here rather than on `RecordingStats`: every kept point passes
    /// through here, live and on the replay that rebuilds state from the
    /// journal, and nothing draws the answer, which the recorder holds out
    /// of observation with the rest of this accumulator, so its turning
    /// costs no view a pass.
    var hasWalkedLeg: Bool { walkedLegs.hasWalkedLeg }

    /// Metres climbed so far, or `nil` until two points have carried a
    /// trusted altitude — see ``ElevationAccumulator/hasChange``.
    ///
    /// Unlike distance, this is never retracted. A stationary window is GPS
    /// wandering across the ground, which the altitude filter has already
    /// smoothed vertically; subtracting a climb that the hiker's own legs
    /// may well have made would be the larger error.
    ///
    /// A resume does end the run being counted, as it does in the watch's
    /// accumulator: the height either side of a pause is two observations,
    /// and the lift or the drive between them is not a climb.
    var elevationGainMeters: Double? {
        elevation.hasChange ? elevation.gainMeters : nil
    }

    /// Metres descended so far, by the same rule as
    /// ``elevationGainMeters`` — the same accumulator, the same deadband and
    /// the same barometric fusion upstream of it — and `nil` in the same
    /// case. Never retracted, for the same reason the climb is not.
    var elevationLossMeters: Double? {
        elevation.hasChange ? elevation.lossMeters : nil
    }

    /// Feeds one accepted fix in.
    ///
    /// Every measure is updated here because this is the one place every
    /// accepted point passes through exactly once — on the live path and on
    /// the replay that rebuilds state from the journal. A moving clock or a
    /// speed window fed from either of those call sites alone would be
    /// silently wrong after a recovery.
    mutating func append(_ point: RecordingPoint) {
        // The speed window measures across the gap between points, so one kept
        // over a pause would count the pause as walking. ``movingTime`` is not
        // reset with it: it drops the paused leg itself, at the point's
        // ``RouteBoundary``, and holds the seconds walked before the pause.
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

    /// Trims the trailing window and adds `point` to it.
    ///
    /// The window keeps the newest sample that is still a full
    /// ``recentSpeedWindow`` behind the latest, rather than dropping
    /// everything older than the cutoff: dropping them all would leave the
    /// span shorter than the window and the speed measured over whatever was
    /// left. It is the same shape ``MovingTimeAccumulator/trim(newest:)``
    /// uses, for the same reason.
    private mutating func appendRecentSample(
        at timestamp: Date,
        distanceMeters: Double
    ) {
        // A fix that does not advance the clock cannot bound a speed, and
        // making it the anchor would divide by a span running backwards.
        // `RecordingFixPolicy` refuses these live; a journal replayed after a
        // crash is the path that can still carry one.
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
        // Through the route point rather than the flag, so the live climb and
        // the saved one end their runs at a pause by one rule:
        // `routeCoordinate` is where `.resumed` becomes the route's boundary.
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
        // too, and counts from the point before it rather than the anchor.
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
