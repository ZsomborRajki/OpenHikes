//
//  WatchWalkAccumulator.swift
//  OpenHikesShared
//
//  What a watch recording adds up to while it is happening: the fixes it kept,
//  the distance, the climb, and the clock with its pauses taken out.
//

import Foundation

/// Whether a fix is worth keeping in a watch recording.
///
/// The thresholds are `RecordingFixPolicy`'s, restated because that type is the
/// app's and takes `CLLocation`s, and held to it by
/// `WatchFixPolicyParityTests`: a watch and a phone on one walk must agree
/// about which fixes were real.
///
/// The phone's speed gate and its course-change escape are left out. Both need
/// a speed and a course this does not take, and past `maximumInterval` the
/// speed gate only delays a fix.
public enum WatchFixPolicy {
    public static let maximumHorizontalAccuracy: Double = 50
    /// Below this the receiver has wandered and the hiker has not moved.
    public static let minimumDisplacement: Double = 5
    /// After this a fix is kept wherever it is, so that a rest leaves a
    /// timestamp and not a gap.
    public static let maximumInterval: TimeInterval = 10

    public static func accepts(
        latitude: Double,
        longitude: Double,
        timestamp: Date,
        horizontalAccuracy: Double,
        after previous: WatchRecordedFix?
    ) -> Bool {
        guard horizontalAccuracy > 0,
              horizontalAccuracy <= maximumHorizontalAccuracy,
              Mercator.isRepresentable(latitude: latitude, longitude: longitude)
        else { return false }
        guard let previous else { return true }
        let interval = timestamp.timeIntervalSince(previous.timestamp)
        // A reordered pair, from two deliveries racing.
        guard interval > 0 else { return false }
        if interval >= maximumInterval { return true }
        let displacement = WatchGeodesy.distanceMeters(
            fromLatitude: previous.latitude,
            longitude: previous.longitude,
            toLatitude: latitude,
            longitude: longitude
        )
        // As on the phone, a fix has to move further than half the receiver's
        // own claimed error, or standing at a viewpoint adds up to half a
        // kilometer.
        return displacement >= max(minimumDisplacement, horizontalAccuracy * 0.5)
    }
}

public struct WatchWalkAccumulator: Sendable, Equatable {
    public private(set) var fixes: [WatchRecordedFix] = []
    public private(set) var distanceMeters: Double = 0
    /// Counted by the rule the phone counts every hike's climb with, so a walk
    /// reads the same on the wrist, in Health and on the hike it becomes.
    private var elevation = ElevationAccumulator()
    public var elevationGainMeters: Double { elevation.gainMeters }
    public var elevationLossMeters: Double { elevation.lossMeters }
    /// The climb as the screen draws it and the walk carries it, or `nil` until
    /// ``ElevationAccumulator/hasChange``, as on the phone: a zero would claim
    /// a level walk nobody measured.
    public var reportedElevationGainMeters: Double? {
        elevation.hasChange ? elevation.gainMeters : nil
    }
    /// Seconds between consecutive kept fixes, with no leg across a pause: the
    /// measure `PreparedRecording.recordedSeconds` is on the phone. Not wall
    /// clock less the pauses, because a list of pauses does not say every time
    /// a recording was not running.
    public private(set) var activeSeconds: TimeInterval = 0

    /// The next kept fix is the one that ends a pause.
    private var isResuming = false

    public init() { /* every total starts at zero */ }

    public var lastFix: WatchRecordedFix? { fixes.last }

    /// Over ``activeSeconds``, which leaves out a pause and counts a rest taken
    /// without one, as the phone's live average does (*Settled decisions* in
    /// `AGENTS.md`).
    public var averageSpeedMetersPerSecond: Double? {
        guard activeSeconds > 0, distanceMeters > 0 else { return nil }
        return distanceMeters / activeSeconds
    }

    /// Offers a fix. Returns whether it was kept.
    @discardableResult public mutating func accept(
        latitude: Double,
        longitude: Double,
        timestamp: Date,
        horizontalAccuracy: Double,
        elevationMeters: Double? = nil
    ) -> Bool {
        guard WatchFixPolicy.accepts(
            latitude: latitude,
            longitude: longitude,
            timestamp: timestamp,
            horizontalAccuracy: horizontalAccuracy,
            after: fixes.last
        ) else { return false }

        let resumes = isResuming
        isResuming = false
        // A receiver can report a height that is not finite, and `JSONEncoder`
        // refuses one, so a single such fix would make the whole finished walk
        // unwritable.
        let height = elevationMeters.flatMap { $0.isFinite ? $0 : nil }
        if let previous = fixes.last, !resumes {
            distanceMeters += WatchGeodesy.distanceMeters(
                fromLatitude: previous.latitude,
                longitude: previous.longitude,
                toLatitude: latitude,
                longitude: longitude
            )
            activeSeconds += timestamp.timeIntervalSince(previous.timestamp)
        }
        accumulateElevation(height, bridging: !resumes)
        fixes.append(
            WatchRecordedFix(
                latitude: latitude,
                longitude: longitude,
                timestamp: timestamp,
                horizontalAccuracy: horizontalAccuracy,
                elevationMeters: height,
                resumesAfterPause: resumes && !fixes.isEmpty
            )
        )
        return true
    }

    /// Marks the recording paused, so that the next fix opens a new leg.
    /// Idempotent: a recovery marks a pause whether or not there was one.
    public mutating func pause() { isResuming = true }

    /// Marks the recording paused from `date`, a moment already behind it, and
    /// takes back every fix kept since.
    ///
    /// An auto-pause is decided minutes into a stop and counted from when the
    /// stop began (``AutoPauseWatch``), so those fixes were the stop's. The
    /// fixes that stay are replayed, as the journal's are, so every total is as
    /// if Pause had been pressed at `date`.
    public mutating func pause(since date: Date) {
        if let cut = fixes.firstIndex(where: { $0.timestamp > date }) {
            var rebuilt = Self()
            for fix in fixes[..<cut] {
                if fix.resumesAfterPause { rebuilt.pause() }
                rebuilt.accept(
                    latitude: fix.latitude,
                    longitude: fix.longitude,
                    timestamp: fix.timestamp,
                    horizontalAccuracy: fix.horizontalAccuracy,
                    elevationMeters: fix.elevationMeters
                )
            }
            self = rebuilt
        }
        pause()
    }

    /// What crosses to the phone, or `nil` if there is not a walk here.
    public func recordedWalk(
        sessionID: UUID,
        startedAt: Date,
        endedAt: Date,
        trailHikeID: UUID? = nil,
        title: String? = nil
    ) -> WatchRecordedWalk? {
        let walk = WatchRecordedWalk(
            sessionID: sessionID,
            startedAt: startedAt,
            endedAt: endedAt,
            distanceMeters: distanceMeters,
            activeSeconds: activeSeconds,
            fixes: fixes,
            trailHikeID: trailHikeID,
            title: title,
            // The phone hands these to Health as they are: `nil` together, as
            // in `HikeWorkoutRequest`, and 0 m for a level walk that was
            // measured.
            elevationGainMeters: reportedElevationGainMeters,
            elevationLossMeters: elevation.hasChange ? elevationLossMeters : nil
        )
        return walk.isWorthKeeping ? walk : nil
    }

    /// - Parameter bridging: whether the hiker walked from the last height to
    ///   this one. Across a pause they did not, so the run ends and nothing is
    ///   climbed.
    private mutating func accumulateElevation(_ height: Double?, bridging: Bool) {
        if !bridging { elevation.endRun() }
        elevation.record(height)
    }
}
