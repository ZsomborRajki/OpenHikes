//
//  WatchRecordingStats.swift
//  OpenHikesWatch
//
//  The figures that change while a hiker walks, held apart from everything that
//  does not: a fix comes about once a second, and a body that read these would
//  run with each. Only the leaf views that show them read them.
//  ``WatchFollowState`` is apart because the two change at different times.
//

import Foundation
import Observation

@MainActor
@Observable
final class WatchRecordingStats {
    /// One property, because the one view that reads any of it reads all of it.
    private(set) var walk = WatchWalkAccumulatorSnapshot()
    /// The last reading, which may not be a live one, and when it was taken:
    /// ``WatchRecordingFigures`` decides whether it is still the heart rate.
    private(set) var heartRateBPM: Double?
    private(set) var heartRateSampledAt: Date?

    func update(from snapshot: WatchWalkAccumulatorSnapshot) {
        walk = snapshot
    }

    func update(heartRateBPM: Double?, sampledAt: Date?) {
        self.heartRateBPM = heartRateBPM
        heartRateSampledAt = sampledAt
    }

    func reset() {
        walk = WatchWalkAccumulatorSnapshot()
        heartRateBPM = nil
        heartRateSampledAt = nil
    }
}

/// What the recorder publishes. Not the accumulator itself, whose thousands of
/// fixes have no business in a view.
struct WatchWalkAccumulatorSnapshot: Sendable, Equatable {
    var distanceMeters: Double = 0
    var activeSeconds: TimeInterval = 0
    var elevationGainMeters: Double?
    var averageSpeedMetersPerSecond: Double?
    /// Answers "is this working?" before there is a distance to show.
    var fixCount = 0
}
