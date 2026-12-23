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

/// What a leg of the saved route is made of.
///
/// `matched` is the geometry the matcher produced, an anchored straight line
/// where it abstained. `gps` is the pair of fixes as they were recorded. A leg
/// with no `rawPoints` answers with `defaultPoints` for it, because dropping
/// the leg would open a hole in the route.
nonisolated enum TrailRouteChoice: Equatable, Sendable {
    case alternative(Int)
    case gps
    case matched
}

nonisolated struct TrailMatchLeg: Sendable {
    let index: Int
    let defaultPoints: [RecordingPoint]
    /// The two recorded fixes this leg spans, for a hiker who picks its GPS
    /// geometry.
    let rawPoints: [RecordingPoint]
    let alternatives: [TrailMatchAlternative]
    /// Names of the trails the matched geometry runs along, empty when the
    /// matcher abstained.
    let trailNames: [String]
    /// Whether the ground this leg spans went unobserved, so every choice
    /// offered for it is an inference.
    let isInferred: Bool
    /// How long the recording went without a fix across this leg. `nil` unless
    /// ``isInferred``.
    let unobservedDuration: TimeInterval?
    /// Whether the matcher found a mapped route across the leg. One that is
    /// `isInferred` and not bridged is a straight line through a stretch
    /// nothing is known about.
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
    let matchedTrailName: String?
    /// The trail under the hiker at the end of the window, and what OSM
    /// records about it. `nil` when the last leg was not confidently matched.
    ///
    /// ``matchedTrailName`` is the trail the whole window mostly ran along,
    /// which a finished hike is named after. The two can differ, and the live
    /// readout wants this one.
    let currentTrail: RecordingTrailContext?
    let legs: [TrailMatchLeg]

    /// Rebuilds the route from a per-leg choice. A leg with no entry keeps the
    /// matcher's own geometry.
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
    /// Whether `next`, the first point of a leg, is the point the leg before
    /// it ends with, drawn again: on the trail in one, perhaps, and where it
    /// was recorded in the other. ``RouteAssembly/isSameFix(_:_:)`` is the one
    /// rule every join goes by.
    func isSameFix(as next: Self) -> Bool {
        RouteAssembly.isSameFix(routeCoordinate, next.routeCoordinate)
    }
}

nonisolated extension [RecordingPoint] {
    /// Appends a route segment, dropping its first point when it is the fix
    /// already at the end: see ``RecordingPoint/isSameFix(as:)``. The point
    /// kept is the earlier leg's, whose flags describe the leg arriving at it,
    /// except at the fix the walk resumed at, where the segment's own is kept
    /// (``RouteAssembly/isResumedAt(_:_:)``).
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
