//
//  RouteReviewSection.swift
//  OpenHikes
//
//  Turns the matcher's per-fix legs, thousands of them in a walked hour, into
//  the handful of sections a hiker can answer for: this stretch, where
//  matching moved my line, trail or GPS?
//
//  Stop saves each section at its ``RouteReviewSection/defaultChoice`` and
//  keeps the question with the hike, where *Edit Route* asks it: see
//  `RecordingAssembly.swift`.

import Foundation
import OpenHikesData

nonisolated struct RouteReviewSection: Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Matching moved the line and is confident about where it went.
        case snapped
        /// More than one plausible route fits the gap.
        case ambiguous
        /// The recording lost its fixes across this stretch. Whatever is drawn
        /// there, a mapped trail or a straight line, is an inference.
        case gap
    }

    /// How far the matched line has to sit from the recorded fix before the
    /// leg counts as moved. Applied only by ``pointsMoved(_:from:)``.
    static let movedThresholdMeters = 1.0

    /// A run stays open across short stretches the matcher left alone, so a
    /// single agreeing leg doesn't split one decision into two.
    static let absorbedUnmovedDistanceMeters = 100.0

    let id: Int
    let kind: Kind
    let legIndices: [Int]
    let alternatives: [TrailMatchAlternative]
    let trailNames: [String]
    /// How long the recording went without a fix across this section, or `nil`
    /// for ground it watched continuously.
    let unobservedDuration: TimeInterval?
    /// Whether the matcher found a mapped route across an unobserved stretch.
    /// Always `true` for a section that isn't a gap.
    let isBridged: Bool

    init(
        id: Int,
        kind: Kind,
        legIndices: [Int],
        alternatives: [TrailMatchAlternative],
        trailNames: [String],
        unobservedDuration: TimeInterval? = nil,
        isBridged: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.legIndices = legIndices
        self.alternatives = alternatives
        self.trailNames = trailNames
        self.unobservedDuration = unobservedDuration
        self.isBridged = isBridged
    }

    /// What the section is saved as until the hiker says otherwise: an
    /// ambiguous stretch keeps the measurement, a confident one the trail the
    /// matcher found, and a gap the mapped route when there was one, which is
    /// a better answer than a straight line through the same unobserved
    /// ground.
    var defaultChoice: TrailRouteChoice {
        switch kind {
        case .ambiguous: .gps
        case .snapped: .matched
        case .gap: isBridged ? .matched : .gps
        }
    }

    var trailName: String? {
        trailNames.min()
    }
}

// MARK: - Building

nonisolated extension RouteReviewSection {
    /// Groups the legs matching changed into reviewable sections. Legs the
    /// matcher left on the recorded line offer no choice, so they are never a
    /// section of their own. A leg across unobserved ground always is one,
    /// because a straight line there would pass for walked ground.
    ///
    /// A paused leg (``legIsPause(_:)``) is in no section, whatever matching
    /// drew: it ends the run before it and is saved as it was drawn.
    static func sections(in result: TrailMatchResult) -> [Self] {
        var sections: [Self] = []
        var run = Run()

        func flush() {
            if let section = run.section(id: sections.count) {
                sections.append(section)
            }
            run = Run()
        }

        for leg in result.legs {
            if legIsPause(leg) {
                // Drawn straight between its anchors, which are on the trail
                // when the walking either side was snapped, so it reads as
                // moved. In the run, one check would span both pieces of
                // walking and the jump between them.
                flush()
                continue
            }
            if !leg.alternatives.isEmpty {
                flush()
                sections.append(
                    Self(
                        id: sections.count,
                        kind: .ambiguous,
                        legIndices: [leg.index],
                        alternatives: leg.alternatives,
                        trailNames: leg.trailNames,
                        unobservedDuration: leg.unobservedDuration
                    )
                )
                continue
            }
            if leg.isInferred {
                // Never folded into a neighbouring run, which would describe
                // it as moved onto a mapped trail and say nothing of the
                // walking nobody recorded.
                flush()
                sections.append(
                    Self(
                        id: sections.count,
                        kind: .gap,
                        legIndices: [leg.index],
                        alternatives: [],
                        trailNames: leg.trailNames,
                        unobservedDuration: leg.unobservedDuration,
                        isBridged: leg.isBridged
                    )
                )
                continue
            }
            if legMoved(leg) {
                run.append(leg, moved: true)
            } else if run.isOpen,
                      run.unmovedDistanceMeters
                      + legDistance(leg) <= absorbedUnmovedDistanceMeters {
                run.append(leg, moved: false)
            } else {
                flush()
            }
        }
        flush()
        return sections
    }

    /// Whether a leg counts as moved for review. A leg with no recorded fixes
    /// has nothing to hand back to GPS, so it is never offered as moved.
    static func legMoved(_ leg: TrailMatchLeg) -> Bool {
        guard !leg.rawPoints.isEmpty else { return false }
        return pointsMoved(leg.defaultPoints, from: leg.rawPoints)
    }

    /// Whether `points` differ from the recorded `raw` fixes they stand in
    /// for: a different count, or any corresponding pair further apart than
    /// ``movedThresholdMeters``.
    ///
    /// The one rule for "moved": ``legMoved(_:)`` picks the legs a hiker
    /// reviews by it, and ``RecordingPreparation`` decides by it whether a
    /// saved hike keeps its raw trace. Two rules could save a leg review
    /// called moved without its trace.
    static func pointsMoved(
        _ points: [RecordingPoint],
        from raw: [RecordingPoint]
    ) -> Bool {
        guard points.count == raw.count else { return true }
        return zip(points, raw).contains { point, rawPoint in
            RouteGeometry.distanceMeters(
                from: point.coordinate,
                to: rawPoint.coordinate
            ) > movedThresholdMeters
        }
    }

    /// Whether `leg` is the jump a pause leaves: it ends at the fix the
    /// recording resumed at. The matcher never routes across one, so there is
    /// no trail on it to ask about, and nobody walked it.
    private static func legIsPause(_ leg: TrailMatchLeg) -> Bool {
        (leg.rawPoints.last ?? leg.defaultPoints.last)?.flags.contains(.resumed) == true
    }

    private static func legDistance(_ leg: TrailMatchLeg) -> Double {
        RouteGeometry.lengthMeters(of: leg.rawPoints.map(\.coordinate))
    }

    /// Accumulates consecutive legs until something ends the run: an ambiguous
    /// leg, a gap, a pause, or a stretch the matcher agreed with that is long
    /// enough to be a separate part of the walk.
    private struct Run {
        private(set) var legIndices: [Int] = []
        private(set) var trailNames: Set<String> = []
        private(set) var unmovedDistanceMeters = 0.0
        private var containsMovedLeg = false

        var isOpen: Bool {
            !legIndices.isEmpty
        }

        mutating func append(_ leg: TrailMatchLeg, moved: Bool) {
            legIndices.append(leg.index)
            trailNames.formUnion(leg.trailNames)
            if moved {
                containsMovedLeg = true
                unmovedDistanceMeters = 0
            } else {
                unmovedDistanceMeters += RouteReviewSection.legDistance(leg)
            }
        }

        func section(id: Int) -> RouteReviewSection? {
            guard containsMovedLeg else { return nil }
            return RouteReviewSection(
                id: id,
                kind: .snapped,
                legIndices: legIndices,
                alternatives: [],
                trailNames: trailNames.sorted()
            )
        }
    }
}
