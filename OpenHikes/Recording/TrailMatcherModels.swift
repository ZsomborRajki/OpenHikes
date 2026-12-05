//
//  TrailMatcherModels.swift
//  OpenHikes
//

import Foundation
import OpenHikesData

nonisolated struct TrailMatchAlternative: Equatable, Sendable {
    let id: Int
    let points: [RecordingPoint]
    let distanceMeters: Double
    let trailNames: [String]
}

nonisolated struct TrailMatchAmbiguity: Equatable, Identifiable, Sendable {
    let id: Int
    /// The geometry this leg drew by default — the same points as the
    /// corresponding ``TrailMatchLeg/defaultPoints``, not the raw fixes.
    let defaultPoints: [RecordingPoint]
    let alternatives: [TrailMatchAlternative]
}

/// What a leg of the saved route is made of.
///
/// `matched` is the geometry the matcher produced — snapped to the trail graph
/// where it was confident, an anchored straight line where it abstained.
/// `gps` is the pair of fixes as they were recorded — a measurement rather
/// than an inference — for every leg that has them. A leg whose `rawPoints`
/// are empty has nothing to give back, and ``TrailMatchLeg/points(for:)``
/// answers with `defaultPoints` instead, since dropping the leg would open a
/// hole in the route.
nonisolated enum TrailRouteChoice: Equatable, Sendable {
    case alternative(Int)
    case gps
    case matched
}

nonisolated struct TrailMatchLeg: Sendable {
    let index: Int
    let defaultPoints: [RecordingPoint]
    /// The two recorded fixes this leg spans, kept so the hiker can hand the
    /// leg back to its GPS geometry during review.
    let rawPoints: [RecordingPoint]
    let alternatives: [TrailMatchAlternative]
    /// Names of the trails the matched geometry runs along, empty when the
    /// matcher abstained.
    let trailNames: [String]
    /// Whether the ground this leg spans went unobserved, so every choice
    /// offered for it is an inference rather than a measurement.
    let isInferred: Bool
    /// How long the recording went without a fix across this leg. `nil` unless
    /// ``isInferred``.
    let unobservedDuration: TimeInterval?
    /// Whether the matcher actually found a mapped route across the leg. A
    /// leg that is `isInferred` but not bridged is the silent case worth
    /// surfacing: a straight line drawn through a stretch nothing is known
    /// about.
    let isBridged: Bool

    init(
        index: Int,
        defaultPoints: [RecordingPoint],
        rawPoints: [RecordingPoint],
        alternatives: [TrailMatchAlternative],
        trailNames: [String],
        isInferred: Bool = false,
        unobservedDuration: TimeInterval? = nil,
        isBridged: Bool = false
    ) {
        self.index = index
        self.defaultPoints = defaultPoints
        self.rawPoints = rawPoints
        self.alternatives = alternatives
        self.trailNames = trailNames
        self.isInferred = isInferred
        self.unobservedDuration = unobservedDuration
        self.isBridged = isBridged
    }
}

nonisolated struct TrailMatchResult: Sendable {
    let points: [RecordingPoint]
    let matchedLegCount: Int
    /// How many legs the hiker will actually be asked about — derived from
    /// ``ambiguities`` rather than counted alongside it, so the two cannot
    /// disagree. They once could: a dense leg the matcher was unsure about
    /// went uncounted *and* unsurfaced, which read as a clean match.
    let ambiguousLegCount: Int
    let matchedTrailName: String?
    /// The trail under the hiker at the end of the window, and what OSM
    /// records about it. `nil` when the last leg was not confidently matched.
    ///
    /// Distinct from ``matchedTrailName`` in tense as well as in content:
    /// that one is the trail the *whole* window mostly ran along and is what a
    /// finished hike is named after, while this describes only where the
    /// hiker is now. On an out-and-back that crosses onto a second path for
    /// the last kilometre the two genuinely disagree, and the live readout
    /// wants this one.
    let currentTrail: RecordingTrailContext?
    let didMoveRoute: Bool
    let ambiguities: [TrailMatchAmbiguity]
    let legs: [TrailMatchLeg]

    /// Rebuilds the route from a per-leg choice. A leg with no entry keeps the
    /// matcher's own geometry, so a partial dictionary only moves what the
    /// hiker actually touched.
    func points(
        resolving choices: [Int: TrailRouteChoice]
    ) -> [RecordingPoint] {
        guard !legs.isEmpty else { return points }
        var output: [RecordingPoint] = []
        for leg in legs {
            output.appendJoiningRoute(leg.points(for: choices[leg.index] ?? .matched))
        }
        return output
    }
}

nonisolated extension TrailMatchLeg {
    func points(for choice: TrailRouteChoice) -> [RecordingPoint] {
        switch choice {
        case .matched: return defaultPoints
        case .gps: return rawPoints.isEmpty ? defaultPoints : rawPoints
        case .alternative(let alternativeID): return alternatives.first { alternative in
            alternative.id == alternativeID
        }?.points ?? defaultPoints
        }
    }
}

nonisolated extension RecordingPoint {
    /// Whether `next`, the first point of a leg, is this one, the point the
    /// leg before it ends with, drawn again: the fix two adjacent legs share,
    /// which may be on the trail in one and where it was recorded in the
    /// other. ``RouteAssembly/isSameFix(_:_:)`` is the rule, and the pieces
    /// Stop keeps and the line *Edit Route* puts together again go by it
    /// too, so the three join a line the same way.
    func isSameFix(as next: Self) -> Bool {
        RouteAssembly.isSameFix(routeCoordinate, next.routeCoordinate)
    }
}

nonisolated extension [RecordingPoint] {
    /// Appends a route segment, dropping its first point when it is the fix
    /// already at the end — see ``RecordingPoint/isSameFix(as:)``. The point
    /// kept is the earlier leg's, whose flags describe the leg arriving at it,
    /// except at the fix the walk resumed at, where the segment's own is
    /// kept, as ``RouteAssembly/isResumedAt(_:_:)`` has the line put together
    /// again keep it.
    mutating func appendJoiningRoute(_ segment: [RecordingPoint]) {
        guard let previous = last, let first = segment.first, previous.isSameFix(as: first) else {
            append(contentsOf: segment)
            return
        }
        if RouteAssembly.isResumedAt(previous.routeCoordinate, first.routeCoordinate) {
            self[count - 1] = first
        }
        append(contentsOf: segment.dropFirst())
    }
}
