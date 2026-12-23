//
//  RecordingTrailNames.swift
//  OpenHikes
//
//  How much of the walk so far ran along each named trail, and the one name,
//  if any, that has earned the hike's title.
//
//  Measured in metres, because fixes are not evenly spread: a rest at a
//  signpost logged once a second would elect the signpost. Measured against
//  the walk's own distance, passed in, so that ground the matcher could not
//  name counts against every trail's share.

import Foundation

nonisolated struct RecordingTrailNames: Equatable, Sendable {
    /// The share of the walk one trail has to cover before its name may be
    /// offered. Half, because it names the whole walk: below that the time of
    /// day and the date are the honest answer. A loop with 45% on each of two
    /// trails gets no suggestion, on purpose.
    static let coverageFloor = 0.5

    /// Metres walked on each named trail.
    private(set) var metersByName: [String: Double] = [:]

    /// Attributes `meters` of walking to whatever the matcher last called the
    /// ground underfoot. A `nil` name is not recorded: those metres dilute
    /// every share through the walk's distance. A stationary window retracts
    /// to zero, hence the guard.
    mutating func add(meters: Double, on trailName: String?) {
        guard let trailName, meters > 0, meters.isFinite else { return }
        metersByName[trailName, default: 0] += meters
    }

    /// The trail that covered at least ``coverageFloor`` of `totalMeters`, the
    /// whole walk's distance, or `nil` when none did. A tie goes to the
    /// alphabetically first name, as in ``TrailMatcher``, and never to the
    /// dictionary's order.
    func dominantName(of totalMeters: Double) -> String? {
        guard totalMeters > 0, totalMeters.isFinite else { return nil }
        let leader = metersByName.max { lhs, rhs in
            if lhs.value == rhs.value { return lhs.key > rhs.key }
            return lhs.value < rhs.value
        }
        guard let leader, leader.value / totalMeters >= Self.coverageFloor else { return nil }
        return leader.key
    }
}
