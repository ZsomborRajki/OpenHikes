//
//  OffTrailWatch.swift
//  OpenHikes
//
//  Whether being off the line has lasted long enough to be worth saying, and
//  whether it has already been said.
//
//  Said once per departure, unlike a pause that goes on moving
//  (``MovementWatch``): a hiker who has been off the route for an hour has
//  noticed it or chosen it. Only rejoining re-arms it. Leaving takes
//  ``MovementReminderPolicy/offTrailMeters`` and returning the follow
//  threshold, and the band between them is neither.
//

import Foundation

nonisolated struct OffTrailWatch: Equatable {
    /// When the current departure began: the first fix past the threshold, not
    /// the latest.
    private var departedAt: Date?
    private var hasReported = false

    /// Records one fix, and answers whether the hiker should be told.
    ///
    /// - Parameter offRouteMeters: `nil` for a fix that could not be matched,
    ///   which is no evidence of being off the route and changes nothing.
    mutating func observed(offRouteMeters: Double?, at date: Date) -> Bool {
        guard let offRouteMeters, offRouteMeters.isFinite else { return false }

        if offRouteMeters <= MovementReminderPolicy.onTrailAgainMeters {
            departedAt = nil
            hasReported = false
            return false
        }

        guard offRouteMeters > MovementReminderPolicy.offTrailMeters else {
            // Neither a departure nor a return.
            return false
        }

        guard let start = departedAt else {
            // The first fix past the threshold only starts the clock.
            departedAt = date
            return false
        }
        guard !hasReported else { return false }
        guard date.timeIntervalSince(start) >= MovementReminderPolicy.offTrailDwell else {
            return false
        }
        hasReported = true
        return true
    }

    /// Called when the walk stops being watched for a while: only time spent
    /// walking it counts. A departure already reported stays reported.
    mutating func restartDwell() {
        if !hasReported { departedAt = nil }
    }

    /// Called when the walk ends, or is no longer followed.
    mutating func reset() {
        departedAt = nil
        hasReported = false
    }

    /// Whether a departure is under way, reported or not.
    var isOffTrail: Bool { departedAt != nil }
}
