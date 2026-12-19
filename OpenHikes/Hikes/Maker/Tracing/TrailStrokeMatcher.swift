//
//  TrailStrokeMatcher.swift
//  OpenHikes
//
//  Putting a line drawn with a finger onto the paths under it.
//
//  ## Why not the nearest path at each spot
//
//  A finger is as wide as the junction it crosses. Snapped spot by spot, a
//  stroke along a ridge path takes the first metres of every side path it
//  passes, and the line it leaves has a spur at each. So the stroke is
//  matched whole, the way a recording is (``TrailMatcher``): each spot along
//  it is given the few paths within its reach, and the one sequence of them
//  is kept that stays near the finger *and* is walked through the graph in
//  about the distance the finger moved. A side path loses to the path the
//  stroke goes on along, because reaching it and coming back is distance the
//  finger never drew.
//
//  The graph work is ``TrailMatcherGraphIndex``'s, as it is for a recording
//  and for a drawn leg: the projections, the candidates' transitions and the
//  shortest paths under them. What is the stroke's own is how the spots are
//  chosen and scored, because a stroke is not a recording. It has no clock
//  and no accuracy, only a reach (``TrailStroke``), and it is sampled a
//  reach apart, so that the finger's wobble between two spots is no wider
//  than the step between them.
//
//  ## One candidate a way
//
//  The graph cuts a way at every node, so the eight segments nearest a spot
//  are usually eight pieces of the one path it is on. The recording's
//  candidates are kept that way because a fix is within metres of its path.
//  A stroke's reach can be hundreds of metres, and the path it means may be
//  the second nearest. So a spot keeps the nearest point of each *way*
//  within reach, and the nearest few ways.
//
//  ## Where no path is found, the stroke stays
//
//  A spot with no path within reach ends the run before it, and the next
//  spot with one begins another. What lies between is handed back as it was
//  drawn (``TrailTracePiece/isMatched``), for the maker to route like any
//  stretch between two stops, or to draw straight where nothing is mapped.
//  Nothing here may block drawing, as nothing in the maker may
//  (`TrailLeg.swift`).
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

/// One stretch of a drawn line: along mapped paths, or where none was found.
///
/// Consecutive pieces share the coordinate they meet at.
nonisolated struct TrailTracePiece: Equatable, Sendable {
    var coordinates: [RouteCoordinate]
    /// Whether the stretch follows the trail graph. One that does not is the
    /// stroke itself, reduced to the points that keep its shape.
    var isMatched: Bool
}

nonisolated enum TrailStrokeMatcher {
    /// How many ways a spot keeps as the ones it may be on.
    static let maximumCandidates = 6
    /// The most spots a stroke is sampled at. A longer one is sampled
    /// further apart, which only a stroke across several screens reaches.
    static let maximumSamples = 240
    /// The most points a stretch no path was found for is kept as. Each is a
    /// stop on the route, so this is how many stops one loose stretch costs.
    static let maximumLoosePoints = 8

    /// The pieces of the line `stroke` follows over `index`'s graph, in the
    /// order it was drawn. A stroke no path was found for at all is one
    /// piece, unmatched.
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

    /// The whole stroke as one piece no path was looked for: what a launch
    /// with no graph, a mode the graph does not route and a stroke the graph
    /// could not be read for all draw.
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
    /// nearest ways first — see the file header.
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

    /// How likely a spot on the stroke is to mean the way `candidate` is on:
    /// a finger is taken to be within half its reach of the path it means
    /// two times in three.
    ///
    /// A road counts as further away than it is, by what a metre of it
    /// costs a drawn leg (``TrailGraphHighway/walkingCost(of:)``): with a
    /// path and a lane both in reach, a hiker drawing a hike means the path.
    /// The walk between two spots cannot say so, because spots a reach apart
    /// are nearly always on one edge or two that meet, where no whole edge
    /// is walked and nothing is weighed.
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
    /// The distance expected is the finger's own, and the walk through the
    /// graph may be several times that: a path switchbacks where a finger
    /// goes straight up, and a whole edge of road costs more than its length
    /// in the index a drawing is routed over
    /// (``TrailMatcherGraphIndex/Network/walking``). No walk turns round on
    /// an edge, since a stroke has no pedometer to say it did.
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
    /// The candidates chosen for the spots from `start` on, one a spot, for
    /// as far as each can be walked to from the one before. Empty where the
    /// first spot has no path within reach.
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
                    ) else { continue }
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
            // Asked once already, in choosing the run, so the shortest paths
            // under it are the ones the index remembers.
            guard let walk = index.transition(from: from, to: to, parameters: asked) else { return [] }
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
    /// `line` without the short stretches it walks out along and straight
    /// back over.
    ///
    /// The run's scores make a spur unlikely, not impossible: a spot's
    /// nearest point on the right path can lie a few metres past a junction
    /// the next spot's walk leaves by. A spur is taken out whole or left
    /// whole, by how far it goes out: one shorter than a step of the stroke
    /// is the finger's width, and a longer one is a dead end the finger went
    /// to the end of and came back from, which is a walk.
    static func withoutSpurs(
        _ line: [CLLocationCoordinate2D],
        shorterThan limit: Double
    ) -> [CLLocationCoordinate2D] {
        var points = line
        var turn = 1
        while turn + 1 < points.count {
            // How many steps either side of the turn say the same points,
            // and how far out they go.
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

    /// Turns the loose spots into the piece between the run before them and
    /// the run after: from where the one ended, through them, to where the
    /// other begins. Two runs with nothing between them still get a piece,
    /// the gap the graph could not be walked across.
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
