//
//  RouteReviewSection.swift
//  OpenHikes
//
//  Turns the matcher's per-fix legs into the handful of sections a hiker can
//  actually review. A leg spans two consecutive fixes, so a walked hour is
//  thousands of them; what a person can answer for is "this stretch, where
//  matching moved my line — trail or GPS?".
//
//  Stop saves each section at its ``defaultChoice`` and keeps the question
//  with the hike, where *Edit Route* asks it — see `RecordingAssembly.swift`.
//
//  A section is walking, so a pause is never in one: the leg from the fix
//  the recording paused at to the one it resumed at is no trail and no
//  distance (`RouteBoundary`), and a question that held it would hold the
//  walking on both sides with it — see ``sections(in:)``.
//

import Foundation
import OpenHikesData

nonisolated struct RouteReviewSection: Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Matching moved the line and is confident about where it went.
        case snapped
        /// More than one plausible route fits the gap.
        case ambiguous
        /// The recording lost its fixes across this stretch. Whatever is drawn
        /// there — a mapped trail the matcher bridged the gap with, or a
        /// straight line where it found none — is an inference, and until this
        /// existed the second case produced no section at all: a straight line
        /// through unobserved ground, presented exactly like walked ground.
        case gap
    }

    /// How far the matched line has to sit from the recorded fix before the
    /// leg counts as moved. Applied only by ``pointsMoved(_:from:)``, which
    /// preparation and review both call, so "moved" means one thing across
    /// them.
    static let movedThresholdMeters = 1.0

    /// A run stays open across short stretches the matcher left alone, so a
    /// single agreeing leg doesn't split one decision into two.
    static let absorbedUnmovedDistanceMeters = 100.0

    let id: Int
    let kind: Kind
    let legIndices: [Int]
    /// The matcher's geometry for the whole run.
    let matchedPoints: [RecordingPoint]
    /// The recorded fixes for the whole run.
    let rawPoints: [RecordingPoint]
    let alternatives: [TrailMatchAlternative]
    let trailNames: [String]
    /// How long the recording went without a fix across this section, when
    /// that is what made it reviewable. `nil` for a section that spans ground
    /// the recording watched continuously.
    let unobservedDuration: TimeInterval?
    /// Whether the matcher found a mapped route across an unobserved stretch.
    /// Always `true` for a section that isn't a gap — there was nothing to
    /// bridge.
    let isBridged: Bool

    init(
        id: Int,
        kind: Kind,
        legIndices: [Int],
        matchedPoints: [RecordingPoint],
        rawPoints: [RecordingPoint],
        alternatives: [TrailMatchAlternative],
        trailNames: [String],
        unobservedDuration: TimeInterval? = nil,
        isBridged: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.legIndices = legIndices
        self.matchedPoints = matchedPoints
        self.rawPoints = rawPoints
        self.alternatives = alternatives
        self.trailNames = trailNames
        self.unobservedDuration = unobservedDuration
        self.isBridged = isBridged
    }

    /// What the section is saved as until the hiker says otherwise: an
    /// ambiguous stretch keeps the measurement, a confident one keeps the
    /// trail the matcher found, and a gap keeps the mapped route when there
    /// was one — a bridged trail is a better answer than a straight line
    /// through the same unobserved ground, and the hiker can still say no.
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

    var matchedDistanceMeters: Double {
        Self.distance(of: matchedPoints)
    }

    var rawDistanceMeters: Double {
        Self.distance(of: rawPoints)
    }

    /// Every choice this section can offer, in the order the review shows them.
    ///
    /// A gap the matcher could not bridge offers exactly one, which makes the
    /// section a notice rather than a question — that it says so at all is the
    /// point, since the alternative is drawing through it in silence.
    var availableChoices: [TrailRouteChoice] {
        switch kind {
        case .snapped: [.matched, .gps]
        case .ambiguous: [.gps] + alternatives.map { .alternative($0.id) }
        case .gap: isBridged ? [.matched, .gps] : [.gps]
        }
    }

    private static func distance(of points: [RecordingPoint]) -> Double {
        RouteGeometry.lengthMeters(of: points.map(\.coordinate))
    }
}

// MARK: - Building

nonisolated extension RouteReviewSection {
    /// Groups the legs matching actually changed into reviewable sections.
    /// Legs the matcher left on the recorded line offer no choice, so they
    /// never become a section of their own — with one exception: a leg that
    /// spans unobserved ground is always its own section even when its
    /// geometry is unremarkable, because "nothing was recorded here" is the
    /// fact worth surfacing and a straight line is exactly how it hides.
    ///
    /// A paused leg (``legIsPause(_:)``) is in no section, whatever matching
    /// drew. It ends the run before it and is saved as it was drawn, kept
    /// ground between two questions rather than inside one.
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
                // Drawn straight between its anchors, and those are on the
                // trail when the walking either side was snapped, so it reads
                // as moved. Folded into the run, one check would span both
                // pieces of walking and the jump between them.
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
                        matchedPoints: leg.defaultPoints,
                        rawPoints: leg.rawPoints,
                        alternatives: leg.alternatives,
                        trailNames: leg.trailNames,
                        unobservedDuration: leg.unobservedDuration
                    )
                )
                continue
            }
            if leg.isInferred {
                // Never folded into a neighbouring run. A gap absorbed into a
                // `.snapped` section would be described as having been moved
                // onto a mapped trail, which says nothing about the half hour
                // of walking nobody recorded.
                flush()
                sections.append(
                    Self(
                        id: sections.count,
                        kind: .gap,
                        legIndices: [leg.index],
                        matchedPoints: leg.defaultPoints,
                        rawPoints: leg.rawPoints,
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
    /// has nothing to hand back to GPS, so it is never offered as moved — a
    /// classification decision of the review's own, kept out of
    /// ``pointsMoved(_:from:)``.
    static func legMoved(_ leg: TrailMatchLeg) -> Bool {
        guard !leg.rawPoints.isEmpty else { return false }
        return pointsMoved(leg.defaultPoints, from: leg.rawPoints)
    }

    /// Whether `points` differ from the recorded `raw` fixes they stand in
    /// for: a different count, or any corresponding pair further apart than
    /// ``movedThresholdMeters``.
    ///
    /// The one rule for "moved", read by ``legMoved(_:)`` to pick the legs a
    /// hiker reviews and by ``RecordingPreparation`` to decide whether a saved
    /// hike keeps its raw trace beside the matched line. Two copies of the
    /// comparison could drift apart, so a leg review called moved would save
    /// without the trace it was moved from, or the reverse.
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
    /// recording resumed at. The matcher never routes across one (the
    /// `.resumed` guard in `TrailMatcherLegs.swift`), so there is no trail on
    /// it to ask about, and nobody walked it.
    private static func legIsPause(_ leg: TrailMatchLeg) -> Bool {
        (leg.rawPoints.last ?? leg.defaultPoints.last)?.flags.contains(.resumed) == true
    }

    private static func legDistance(_ leg: TrailMatchLeg) -> Double {
        distance(of: leg.rawPoints)
    }

    /// Accumulates consecutive legs until something ends the run: an ambiguous
    /// leg, a gap, a pause, or a stretch the matcher agreed with that is long
    /// enough to be a separate part of the walk.
    private struct Run {
        private(set) var legIndices: [Int] = []
        private(set) var matchedPoints: [RecordingPoint] = []
        private(set) var rawPoints: [RecordingPoint] = []
        private(set) var trailNames: Set<String> = []
        private(set) var unmovedDistanceMeters = 0.0
        private var containsMovedLeg = false

        var isOpen: Bool {
            !legIndices.isEmpty
        }

        mutating func append(_ leg: TrailMatchLeg, moved: Bool) {
            legIndices.append(leg.index)
            matchedPoints.appendJoiningRoute(leg.defaultPoints)
            rawPoints.appendJoiningRoute(leg.rawPoints)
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
                matchedPoints: matchedPoints,
                rawPoints: rawPoints,
                alternatives: [],
                trailNames: trailNames.sorted()
            )
        }
    }
}
