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

    /// The trail the most matched legs run along, and the first by name of two
    /// that share the most.
    var matchedTrailName: String? {
        var counts: [String: Int] = [:]
        for name in legs.flatMap(\.trailNames) { counts[name, default: 0] += 1 }
        return counts.max { lhs, rhs in
            if lhs.value == rhs.value { return lhs.key > rhs.key }
            return lhs.value < rhs.value
        }?.key
    }
}
