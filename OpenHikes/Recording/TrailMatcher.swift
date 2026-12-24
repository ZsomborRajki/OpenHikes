//
//  TrailMatcher.swift
//  OpenHikes
//
//  On-device HMM map matching over a cached OSM walking graph. Low-confidence
//  legs remain GPS geometry; matching is allowed to abstain.
//

import CoreLocation
import Foundation
import OpenHikesData

nonisolated enum TrailMatcher {
    static let maximumCandidatesPerFix = 8
    static let minimumCoordinateDistanceMeters = 0.05

    typealias Candidate = TrailMatcherCandidate
    typealias GraphIndex = TrailMatcherGraphIndex
    typealias Transition = TrailMatcherTransition

    static let minimumSigmaMeters = 4.0
    static let confidenceRatio = 1.15
    static let confidenceLogMargin = log(confidenceRatio)
    static let sparseInterval: TimeInterval = 90
    static let sparseDisplacement: CLLocationDistance = 200
    static let sparseMaximumSpeedMPS = 2.5
    static let denseMaximumSpeedMPS = 3.5
    static let minimumTransitionDistanceMeters = 75.0
    static let evidenceDistanceMarginFactor = 1.2
    /// How much longer the trail a dense leg declined has to be than the line
    /// it drew before the hiker is asked about it.
    ///
    /// A dense leg is routed one way, so all it can offer is the trail it
    /// found against the raw line it drew, and asked every time that is 74 to
    /// 130 sections after a walk. For an ordinary noisy leg the declined trail
    /// is typically the shorter, and at the 90th percentile under 5 m longer
    /// at 8 m accuracy. A cut switchback corner loses 29 m.
    ///
    /// This sits above the noise and below the corner. Higher hides lost
    /// distance, and towards 10 m ordinary legs come back.
    static let minimumDeclinedDetourMeters = 20.0
    static let widgetSourcedAccuracyWeight = 1.5

    /// When the matcher has no evidence across a leg at all. Well above
    /// ``sparseInterval``, whose fixes are still close enough to bound the
    /// ground between them. Past these the recording stopped observing, and
    /// whatever is drawn is an inference.
    static let gapInterval: TimeInterval = 240
    static let gapDisplacement: CLLocationDistance = 400

    /// Hard ceiling on how far the matcher will route between two consecutive
    /// fixes, however long the silence.
    ///
    /// `interval * sparseMaximumSpeedMPS` alone lets a phone that spent two
    /// hours in a pack ask for an 18 km search inside a save the hiker is
    /// waiting on. That far apart a shortest path is no evidence, so the
    /// matcher abstains and the leg is reported as a gap.
    static let maximumBridgeDistanceMeters: CLLocationDistance = 3000

    /// The same ceiling when the pedometer can say how far the walk across the
    /// gap was. The evidence then bounds the search, and this only has to stop
    /// a broken reading, implausibly large.
    static let absoluteBridgeDistanceMeters: CLLocationDistance = 20_000

    static func needsDistanceEvidence(
        from previous: RecordingPoint,
        to current: RecordingPoint
    ) -> Bool {
        areApart(previous, current, byMoreThan: sparseInterval, or: sparseDisplacement)
    }

    /// Whether the ground between two consecutive fixes went unobserved.
    static func isGap(
        from previous: RecordingPoint,
        to current: RecordingPoint
    ) -> Bool {
        areApart(previous, current, byMoreThan: gapInterval, or: gapDisplacement)
    }

    /// Whether two consecutive fixes are more than `interval` or
    /// `displacement` apart with the recording running between them. The two
    /// sides of a pause never are: nothing is missing, and nothing should be
    /// inferred across it.
    private static func areApart(
        _ previous: RecordingPoint,
        _ current: RecordingPoint,
        byMoreThan interval: TimeInterval,
        or displacement: CLLocationDistance
    ) -> Bool {
        guard !current.flags.contains(.resumed) else { return false }
        return current.timestamp.timeIntervalSince(previous.timestamp) > interval
            || RouteGeometry.distanceMeters(
                from: previous.coordinate,
                to: current.coordinate
            ) > displacement
    }

    /// Matches without occupying the main actor, in the caller's own task, so
    /// that live matching's cancel on every reschedule stops the work.
    @concurrent
    static func matchOffMain(
        points: [RecordingPoint],
        graph: TrailGraph,
        gapDistances: [Int: Double] = [:]
    ) async -> TrailMatchResult {
        assertOffMainThread("Trail matching must stay off the main thread")
        return match(points: points, graph: graph, gapDistances: gapDistances)
    }

    static func match(
        points: [RecordingPoint],
        graph: TrailGraph,
        gapDistances: [Int: Double] = [:]
    ) -> TrailMatchResult {
        guard points.count > 1, !graph.isEmpty else { return emptyMatchResult(points: points) }
        var index = GraphIndex(graph: graph)
        let candidates = points.map { pt in index.candidates(for: pt) }
        let selection = viterbiAndBacktrack(
            points: points,
            candidates: candidates,
            gapDistances: gapDistances,
            index: &index
        )
        let legs = buildMatchingLegs(
            points: points,
            selection: selection,
            gapDistances: gapDistances,
            index: &index
        )
        let anchors = buildAnchoredPoints(
            points: points,
            legs: legs,
            selected: selection.selected
        )
        let (output, matchLegs) = buildOutputSegments(
            points: points,
            legs: legs,
            anchors: anchors
        )
        return TrailMatchResult(
            points: output,
            matchedTrailName: matchedTrailName(legs: legs),
            currentTrail: currentTrail(legs: legs, selected: selection.selected, index: index),
            legs: matchLegs
        )
    }
}

// MARK: - Leg types
//
// Internal rather than file-private: the leg and output building that consumes
// them lives in `TrailMatcherLegs.swift`, and they are the vocabulary the two
// files share. Nothing outside the matcher constructs them.

nonisolated extension TrailMatcher {
    struct MatchLeg {
        let transition: Transition?
        let isConfident: Bool
        /// Whether the ground this leg spans went unobserved: see
        /// ``TrailMatcher/isGap(from:to:)``. Independent of confidence,
        /// because a gap bridged along a mapped trail is still a gap.
        let isGap: Bool
    }

    struct ViterbiUpdate {
        let pointIndex: Int
        let candidate: Candidate
        let scoreMargin: Double
        let blockID: Int
    }

    /// Everything the Viterbi pass decided, per fix: the state it settled on,
    /// how much better that state was than its runner-up, and which contiguous
    /// run of fixes it belongs to.
    struct ViterbiSelection {
        let selected: [Candidate?]
        let scoreMargins: [Double]
        let blockIDs: [Int?]
    }
}

// MARK: - Viterbi

nonisolated private extension TrailMatcher {
    static func viterbiAndBacktrack(
        points: [RecordingPoint],
        candidates: [[Candidate]],
        gapDistances: [Int: Double],
        index: inout GraphIndex
    ) -> ViterbiSelection {
        var selected = [Candidate?](repeating: nil, count: points.count)
        var scoreMargins = [Double](repeating: -.infinity, count: points.count)
        var blockIDs = [Int?](repeating: nil, count: points.count)
        var blockID = 0
        var start = 0
        while start < points.count {
            while start < points.count, candidates[start].isEmpty {
                start += 1
            }
            guard start < points.count else { break }
            let (scoreHistory, backHistory, end) = forwardViterbiPass(
                start: start,
                points: points,
                candidates: candidates,
                gapDistances: gapDistances,
                index: &index
            )
            guard let bestFinal = bestIndex(in: scoreHistory[scoreHistory.count - 1]) else {
                start += 1
                continue
            }
            let updates = backtrackViterbi(
                start: start,
                bestFinal: bestFinal,
                blockID: blockID,
                scoreHistory: scoreHistory,
                backHistory: backHistory,
                candidates: candidates
            )
            for update in updates {
                selected[update.pointIndex] = update.candidate
                scoreMargins[update.pointIndex] = update.scoreMargin
                blockIDs[update.pointIndex] = update.blockID
            }
            blockID += 1
            start = end + 1
        }
        return ViterbiSelection(selected: selected, scoreMargins: scoreMargins, blockIDs: blockIDs)
    }

    static func forwardViterbiPass(
        start: Int,
        points: [RecordingPoint],
        candidates: [[Candidate]],
        gapDistances: [Int: Double],
        index: inout GraphIndex
    ) -> (scoreHistory: [[Double]], backHistory: [[Int]], end: Int) {
        var scoreHistory = [
            candidates[start].map { candidate in
                emissionLogProbability(candidate, for: points[start])
            },
        ]
        var backHistory: [[Int]] = []
        var end = start
        while end + 1 < points.count {
            let next = end + 1
            guard !points[next].flags.contains(.resumed),
                  !candidates[next].isEmpty else { break }
            let previousScores = scoreHistory[scoreHistory.count - 1]
            var nextScores = [Double](repeating: -.infinity, count: candidates[next].count)
            var nextBack = [Int](repeating: -1, count: candidates[next].count)
            let parameters = transitionParameters(
                from: points[end],
                to: points[next],
                evidenceDistance: gapDistances[next]
            )
            for currentIndex in candidates[next].indices {
                for previousIndex in candidates[end].indices {
                    guard previousScores[previousIndex].isFinite,
                          let transition = index.transition(
                              from: candidates[end][previousIndex],
                              to: candidates[next][currentIndex],
                              parameters: parameters
                          )
                    else { continue }
                    let score = previousScores[previousIndex]
                        + transitionLogProbability(
                            transition.path.distanceMeters,
                            parameters: parameters
                        )
                        + emissionLogProbability(
                            candidates[next][currentIndex],
                            for: points[next]
                        )
                    if score > nextScores[currentIndex] {
                        nextScores[currentIndex] = score
                        nextBack[currentIndex] = previousIndex
                    }
                }
            }
            guard nextScores.contains(where: \.isFinite) else { break }
            scoreHistory.append(nextScores)
            backHistory.append(nextBack)
            end = next
        }
        return (scoreHistory, backHistory, end)
    }

    static func backtrackViterbi(
        start: Int,
        bestFinal: Int,
        blockID: Int,
        scoreHistory: [[Double]],
        backHistory: [[Int]],
        candidates: [[Candidate]]
    ) -> [ViterbiUpdate] {
        var updates: [ViterbiUpdate] = []
        var chosen = bestFinal
        for localIndex in stride(from: scoreHistory.count - 1, through: 0, by: -1) {
            let pointIndex = start + localIndex
            let candidate = candidates[pointIndex][chosen]
            let scoreMargin = margin(
                for: chosen,
                in: scoreHistory[localIndex],
                candidates: candidates[pointIndex]
            )
            updates.append(
                ViterbiUpdate(
                    pointIndex: pointIndex,
                    candidate: candidate,
                    scoreMargin: scoreMargin,
                    blockID: blockID
                )
            )
            if localIndex > 0 {
                chosen = backHistory[localIndex - 1][chosen]
            }
        }
        return updates
    }
}
