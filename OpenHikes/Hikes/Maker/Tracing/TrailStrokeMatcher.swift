//
//  TrailStrokeMatcher.swift
//  OpenHikes
//
//  Putting a line drawn with a finger onto the paths under it.
//
//  **Not the nearest path at each spot.** A finger is as wide as the junction
//  it crosses, so a stroke along a ridge would take the first metres of every
//  side path. The stroke is matched whole, as a recording is
//  (``TrailMatcher``): each spot has a few candidates, and the sequence kept
//  stays near the finger *and* is walked through the graph in about the
//  distance the finger moved. It has no clock and no accuracy, only a reach,
//  and is sampled a reach apart, so that the finger's wobble is no wider than
//  the step.
//
//  **One candidate a way.** The graph cuts a way at every node, so the
//  nearest eight segments are usually pieces of one path. A stroke's reach
//  can be hundreds of metres, and the path it means may be the second
//  nearest.
//
//  **Where no path is found, the stroke stays**
//  (``TrailTracePiece/isMatched``), for the maker to route or draw straight.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

/// One stretch of a drawn line: along mapped paths, or where none was found.
/// Consecutive pieces share the coordinate they meet at.
nonisolated struct TrailTracePiece: Equatable, Sendable {
    var coordinates: [RouteCoordinate]
    /// Whether the stretch follows the trail graph. One that does not is the
    /// stroke, reduced to the points that keep its shape.
    var isMatched: Bool
}

nonisolated enum TrailStrokeMatcher {
    /// How many ways a spot keeps as the ones it may be on.
    static let maximumCandidates = 6
    /// The most spots a stroke is sampled at. A longer one, across several
    /// screens, is sampled further apart.
    static let maximumSamples = 240
    /// The most points a stretch no path was found for is kept as. Each is a
    /// stop on the route.
    static let maximumLoosePoints = 8

    /// The pieces of the line `stroke` follows over `index`'s graph, in the
    /// order it was drawn.
    static func match(_ stroke: TrailStroke, using index: inout TrailMatcherGraphIndex) -> [TrailTracePiece] {
        let line = stroke.coordinates.map(\.clCoordinate)
        let samples = TrailStrokeGeometry.resampled(line, every: stroke.reachMeters, limit: maximumSamples)
        guard samples.count > 1 else { return [] }
        let candidates = samples.map { Self.candidates(for: $0, within: stroke.reachMeters, in: index) }
        var builder = PieceBuilder(reachMeters: stroke.reachMeters)
        var start = 0
        while start < samples.count {
            let run = bestRun(from: start, samples: samples, candidates: candidates, stroke: stroke, index: &index)
            let path = path(through: run, samples: samples, from: start, stroke: stroke, index: &index)
            if path.count > 1 {
                builder.addMatched(path)
                start += run.count
            } else {
                builder.addLoose(samples[start])
                start += 1
            }
        }
        return builder.finished()
    }

    /// The whole stroke as one piece no path was looked for: with no graph, or
    /// in a mode the graph does not route.
    static func loose(_ stroke: TrailStroke) -> [TrailTracePiece] {
        let kept = TrailStrokeGeometry.simplified(
            stroke.coordinates.map(\.clCoordinate),
            tolerance: stroke.reachMeters,
            limit: maximumLoosePoints
        )
        guard kept.count > 1 else { return [] }
        return [TrailTracePiece(coordinates: kept.map(RouteCoordinate.init), isMatched: false)]
    }
}

// MARK: - Candidates and scores

nonisolated extension TrailStrokeMatcher {
    /// The nearest point of each way within `reach` of `coordinate`, the
    /// nearest ways first.
    static func candidates(
        for coordinate: CLLocationCoordinate2D,
        within reach: Double,
        in index: TrailMatcherGraphIndex
    ) -> [TrailMatcherCandidate] {
        var nearest: [Int64: TrailMatcherCandidate] = [:]
        index.forEachProjection(of: coordinate, within: reach) { projection in
            let way = index.edges[projection.edgeIndex].id.wayID
            if let held = nearest[way], held < projection { return }
            nearest[way] = projection
        }
        return nearest.values.min(count: maximumCandidates)
    }

    /// How likely a spot on the stroke is to mean the way `candidate` is on: a
    /// finger is taken to be within half its reach of the path it means two
    /// times in three.
    ///
    /// A road counts as further away than it is
    /// (``TrailGraphHighway/walkingCost(of:)``), because a hiker drawing a hike
    /// means the path beside it. The walk between two spots cannot say so:
    /// spots a reach apart are nearly always on one edge or two that meet,
    /// where nothing is weighed.
    private static func emission(
        _ candidate: TrailMatcherCandidate,
        reach: Double,
        in index: TrailMatcherGraphIndex
    ) -> Double {
        let sigma = reach / 2
        let off = candidate.offRouteMeters * index.edgeWeights[candidate.edgeIndex]
        return -(off * off) / (2 * sigma * sigma)
    }

    /// What the graph is asked between two consecutive spots.
    ///
    /// The walk may be several times the finger's own distance: a path
    /// switchbacks where a finger goes straight up, and a road costs more than
    /// its length. No walk turns round on an edge, because nothing says the
    /// finger did.
    private static func parameters(
        from previous: CLLocationCoordinate2D,
        to next: CLLocationCoordinate2D,
        reach: Double
    ) -> TrailMatcherTransitionParameters {
        let drawn = RouteGeometry.distanceMeters(from: previous, to: next)
        return TrailMatcherTransitionParameters(
            expectedDistance: drawn,
            maximumDistance: drawn * 4 + reach * 3,
            beta: reach,
            isSparse: false,
            hasDistanceEvidence: false,
            startEndpointTolerance: TrailMatcher.minimumSigmaMeters,
            endEndpointTolerance: TrailMatcher.minimumSigmaMeters
        )
    }
}

// MARK: - The run

nonisolated private extension TrailStrokeMatcher {
    /// The candidates chosen for the spots from `start` on, one a spot, for as
    /// far as each can be walked to from the one before. Empty where the first
    /// spot has no path within reach.
    static func bestRun(
        from start: Int,
        samples: [CLLocationCoordinate2D],
        candidates: [[TrailMatcherCandidate]],
        stroke: TrailStroke,
        index: inout TrailMatcherGraphIndex
    ) -> [TrailMatcherCandidate] {
        let reach = stroke.reachMeters
        var scores = candidates[start].map { emission($0, reach: reach, in: index) }
        guard !scores.isEmpty else { return [] }
        var back: [[Int]] = []
        var end = start
        while end + 1 < samples.count, !candidates[end + 1].isEmpty {
            let next = end + 1
            let asked = parameters(from: samples[end], to: samples[next], reach: reach)
            var nextScores = [Double](repeating: -.infinity, count: candidates[next].count)
            var nextBack = [Int](repeating: -1, count: candidates[next].count)
            for (current, candidate) in candidates[next].indexed() {
                for (previous, score) in scores.indexed() where score.isFinite {
                    guard let walk = index.transition(
                        from: candidates[end][previous],
                        to: candidate,
                        parameters: asked
                    )?.path else { continue }
                    let total = score
                        - abs(walk.distanceMeters - asked.expectedDistance) / asked.beta
                        + emission(candidate, reach: reach, in: index)
                    if total > nextScores[current] {
                        nextScores[current] = total
                        nextBack[current] = previous
                    }
                }
            }
            guard nextScores.contains(where: \.isFinite) else { break }
            scores = nextScores
            back.append(nextBack)
            end = next
        }
        let finite = scores.indexed().filter(\.element.isFinite)
        guard var chosen = finite.max(by: { $0.element < $1.element })?.index else { return [] }
        var run: [TrailMatcherCandidate] = []
        for step in stride(from: back.count, through: 0, by: -1) {
            run.append(candidates[start + step][chosen])
            if step > 0 { chosen = back[step - 1][chosen] }
        }
        return run.reversed()
    }

    /// The line through a run's candidates, or none for a run of fewer than
    /// two: one spot on a path is a place, not a stretch of it.
    static func path(
        through run: [TrailMatcherCandidate],
        samples: [CLLocationCoordinate2D],
        from start: Int,
        stroke: TrailStroke,
        index: inout TrailMatcherGraphIndex
    ) -> [CLLocationCoordinate2D] {
        guard run.count > 1 else { return [] }
        var line = [run[0].projectedCoordinate]
        let spots = samples[start...].adjacentPairs()
        for ((from, to), (previous, next)) in zip(run.adjacentPairs(), spots) {
            let asked = parameters(from: previous, to: next, reach: stroke.reachMeters)
            // Asked once already, in choosing the run, so the index remembers
            // the shortest paths under it.
            guard let walk = index.transition(from: from, to: to, parameters: asked)?.path else { return [] }
            line.append(contentsOf: walk.coordinates)
        }
        let cleaned = withoutSpurs(TrailMatcher.deduplicated(line), shorterThan: stroke.reachMeters)
        return cleaned.count > 1 ? cleaned : []
    }

    static func isSame(_ first: CLLocationCoordinate2D, _ second: CLLocationCoordinate2D) -> Bool {
        RouteGeometry.distanceMeters(from: first, to: second) <= TrailMatcher.minimumCoordinateDistanceMeters
    }
}

// MARK: - Spurs

nonisolated extension TrailStrokeMatcher {
    /// `line` without the short stretches it walks out along and straight back
    /// over.
    ///
    /// The scores make a spur unlikely, not impossible: a spot's nearest point
    /// can lie a few metres past the junction the next walk leaves by. A spur
    /// shorter than a step of the stroke is the finger's width. A longer one is
    /// a dead end the finger went to the end of, and stays.
    static func withoutSpurs(
        _ line: [CLLocationCoordinate2D],
        shorterThan limit: Double
    ) -> [CLLocationCoordinate2D] {
        var points = line
        var turn = 1
        while turn + 1 < points.count {
            // How many steps either side of the turn say the same points, and
            // how far out they go.
            var steps = 0
            var arm = 0.0
            while turn - steps - 1 >= 0, turn + steps + 1 < points.count,
                  isSame(points[turn - steps - 1], points[turn + steps + 1]) {
                arm += RouteGeometry.distanceMeters(from: points[turn - steps - 1], to: points[turn - steps])
                steps += 1
            }
            if steps > 0, arm <= limit {
                points.removeSubrange((turn - steps + 1)...(turn + steps))
                turn = max(1, turn - steps)
            } else {
                turn += 1
            }
        }
        return points
    }
}

// MARK: - Pieces

/// Puts runs and the spots between them together as pieces that share their
/// joints.
nonisolated private struct PieceBuilder {
    let reachMeters: Double
    private var pieces: [TrailTracePiece] = []
    /// The spots since the last run that no path was found for.
    private var loose: [CLLocationCoordinate2D] = []

    init(reachMeters: Double) {
        self.reachMeters = reachMeters
    }

    mutating func addLoose(_ sample: CLLocationCoordinate2D) {
        loose.append(sample)
    }

    mutating func addMatched(_ path: [CLLocationCoordinate2D]) {
        if let first = path.first { closeLoose(endingAt: first) }
        pieces.append(TrailTracePiece(coordinates: path.map(RouteCoordinate.init), isMatched: true))
    }

    mutating func finished() -> [TrailTracePiece] {
        closeLoose(endingAt: nil)
        return pieces
    }

    /// Turns the loose spots into the piece between the run before them and the
    /// run after. Two runs with nothing between them still get a piece, the gap
    /// the graph could not be walked across.
    private mutating func closeLoose(endingAt next: CLLocationCoordinate2D?) {
        let previous = pieces.last?.coordinates.last?.clCoordinate
        guard !loose.isEmpty || (previous != nil && next != nil) else { return }
        let line = [previous].compacted() + loose + [next].compacted()
        loose = []
        let kept = TrailStrokeGeometry.simplified(
            line,
            tolerance: reachMeters,
            limit: TrailStrokeMatcher.maximumLoosePoints
        )
        let coordinates = kept.map(RouteCoordinate.init).removingRepeats()
        guard coordinates.count > 1 else { return }
        pieces.append(TrailTracePiece(coordinates: coordinates, isMatched: false))
    }
}
