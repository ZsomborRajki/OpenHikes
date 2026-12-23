//
//  TrailMatchResult+Legs.swift
//  OpenHikesTests
//

@testable import OpenHikes

nonisolated extension TrailMatchResult {
    /// How many legs the matcher put on a trail.
    var matchedLegCount: Int {
        legs.count(where: \.isBridged)
    }

    /// The legs the hiker has a route to choose for.
    var ambiguousLegs: [TrailMatchLeg] {
        legs.filter { !$0.alternatives.isEmpty }
    }
}
