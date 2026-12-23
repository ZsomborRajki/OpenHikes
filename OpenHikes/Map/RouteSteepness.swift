//
//  RouteSteepness.swift
//  OpenHikes
//
//  How steep each stretch of a route is, from the heights its own points
//  carry, on the ``RouteShade`` scale.
//
//  A grade is measured over a window of route, never point to point:
//  neighboring points disagree about height by more than the ground between
//  them rises. The heights are averaged over a short stretch first, and the
//  grade is then taken across two hundred meters. Over one hundred, an
//  elevation service's error alone was a whole step of the scale. A stretch
//  shorter than ``minimumStretchMeters`` takes a neighbor's color. Up and down
//  count alike.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated enum RouteSteepness {
    /// How much route one grade is measured across.
    static let windowMeters = 200.0
    /// How far either side of a point its height is averaged over.
    static let smoothingRadiusMeters = 50.0
    /// The shortest stretch drawn in a color of its own: see
    /// ``absorbingShort(_:along:)``.
    static let minimumStretchMeters = 300.0

    struct Run: Sendable {
        let shade: RouteShade
        /// The route's own points along the stretch, never fewer than two.
        let coordinates: [CLLocationCoordinate2D]
        /// The same stretch as distances along the route, for the elevation graph.
        let meters: ClosedRange<Double>
    }

    /// The grade, in percent, at which each step of the scale after the first
    /// begins. Set for mountain paths, where an ordinary climb to a hut runs at
    /// 15–20% and a lower scale draws most of a day in its last two steps. Round
    /// numbers, so the key can print them.
    static let thresholdsPercent: [Double] = [10, 15, 20, 30, 40]

    /// Where a grade, in percent and either way, falls on the scale.
    static func shade(forGradePercent grade: Double) -> RouteShade {
        let step = thresholdsPercent.partitioningIndex { abs(grade) < $0 }
        return RouteShade.scale[step]
    }

    /// The least grade, in percent, drawn in `shade`.
    static func lowerBoundPercent(of shade: RouteShade) -> Double {
        shade == .easiest ? 0 : thresholdsPercent[shade.rawValue - 1]
    }

    /// ``runs(route:)`` off the main actor.
    @concurrent
    static func measuredRuns(route: [RouteCoordinate]) async -> [Run] {
        runs(route: route)
    }

    /// Every stretch of `route` that has heights to measure, in order.
    ///
    /// A point with no usable height closes the window it falls in without
    /// measuring it, so the line keeps the hike's own color across the gap. The
    /// last window of a stretch, under half a window long, is folded into the one
    /// before it, because a slope over a few meters is noise.
    ///
    /// A pause closes the window too, because the height across it was gained by
    /// car or by lift (``RouteBoundary``), and the stretches either side never
    /// join.
    static func runs(route: [RouteCoordinate]) -> [Run] {
        let heights = smoothedHeights(of: route)
        let along = RouteTrim.distances(along: route)
        var builder = Builder(route: route, heights: heights, along: along)
        for piece in route.trailRuns.pieces {
            var windowStart: Int?
            for index in piece {
                guard heights[index] != nil else {
                    if let start = windowStart { builder.closeTail(from: start, to: index - 1) }
                    windowStart = nil
                    continue
                }
                guard let start = windowStart else {
                    windowStart = index
                    continue
                }
                guard along[index] - along[start] >= windowMeters else { continue }
                builder.add(from: start, to: index)
                windowStart = index
            }
            if let start = windowStart { builder.closeTail(from: start, to: piece.upperBound - 1) }
        }
        return builder.runs
    }

    /// Each point's height averaged over the route within
    /// ``smoothingRadiusMeters`` of it, or `nil` where it has no usable height.
    ///
    /// Over distance, not over points, which bunch up on hairpins and at stops.
    /// Never across a gap or a pause, and near the end of a stretch over the same
    /// distance either side, so a steady climb keeps its grade to its last point.
    static func smoothedHeights(of route: [RouteCoordinate]) -> [Double?] {
        var smoothed = [Double?](repeating: nil, count: route.count)
        for piece in route.trailRuns.pieces {
            var index = piece.lowerBound
            while index < piece.upperBound {
                guard route[index].elevation?.isFinite == true else {
                    index += 1
                    continue
                }
                // Up to the next point with no height, or the end of the piece.
                let end = route[(index + 1)..<piece.upperBound].firstIndex { $0.elevation?.isFinite != true }
                let stretch = index..<(end ?? piece.upperBound)
                smoothStretch(route[stretch], into: &smoothed)
                index = stretch.upperBound
            }
        }
        return smoothed
    }

    /// ``smoothedHeights(of:)`` for one stretch whose every point has a height.
    private static func smoothStretch(_ stretch: ArraySlice<RouteCoordinate>, into smoothed: inout [Double?]) {
        let heights = stretch.map { $0.elevation ?? 0 }
        let along = stretch.adjacentPairs().reductions(0.0) { traveled, leg in
            traveled + RouteGeometry.distanceMeters(from: leg.0.clCoordinate, to: leg.1.clCoordinate)
        }
        // The area under the profile up to each point, the height running straight
        // between neighbors.
        let areas = zip(along.adjacentPairs(), heights.adjacentPairs()).reductions(0.0) { area, step in
            let ((start, end), (startHeight, endHeight)) = step
            return area + (end - start) * (startHeight + endHeight) / 2
        }
        func area(upTo distance: Double) -> Double {
            let next = along.partitioningIndex { $0 > distance }
            guard next < along.count else { return areas[areas.count - 1] }
            let previous = next - 1
            let covered = distance - along[previous]
            let reached = heights[previous]
                + (heights[next] - heights[previous]) * covered / (along[next] - along[previous])
            return areas[previous] + covered * (heights[previous] + reached) / 2
        }
        let total = along[along.count - 1]
        for offset in along.indices {
            let radius = min(smoothingRadiusMeters, along[offset], total - along[offset])
            smoothed[stretch.startIndex + offset] = radius > 0
                ? (area(upTo: along[offset] + radius) - area(upTo: along[offset] - radius)) / (2 * radius)
                : heights[offset]
        }
    }

    /// One stretch of a single shade, as the route indices it spans.
    private struct Piece {
        var shade: RouteShade
        var start: Int
        var end: Int
        /// Whether it begins where the piece before it ends, with no gap and no pause
        /// between.
        var joinsPrevious: Bool
    }

    /// Joins measured windows into runs of one shade.
    private struct Builder {
        let route: [RouteCoordinate]
        let heights: [Double?]
        /// ``RouteTrim/distances(along:)`` of `route`, as the route's length and the
        /// elevation graph's axis are measured.
        let along: [Double]
        private var pieces: [Piece] = []

        init(route: [RouteCoordinate], heights: [Double?], along: [Double]) {
            self.route = route
            self.heights = heights
            self.along = along
        }

        /// The pieces with every short one given to its neighbour, as runs.
        var runs: [Run] {
            RouteSteepness.absorbingShort(pieces, along: along).map { piece in
                Run(
                    shade: piece.shade,
                    coordinates: route[piece.start...piece.end].map(\.clCoordinate),
                    meters: along[piece.start]...along[piece.end]
                )
            }
        }

        mutating func add(from start: Int, to end: Int) {
            let length = along[end] - along[start]
            guard end > start, length > 0, let from = heights[start], let to = heights[end] else { return }
            let shade = RouteSteepness.shade(forGradePercent: (to - from) / length * 100)
            append(shade, from: start, to: end)
        }

        /// The window a stretch ends in, which is short of a full one.
        mutating func closeTail(from start: Int, to end: Int) {
            guard end > start else { return }
            if along[end] - along[start] < RouteSteepness.windowMeters / 2,
               let previous = pieces.last, previous.end == start {
                append(previous.shade, from: start, to: end)
            } else {
                add(from: start, to: end)
            }
        }

        private mutating func append(_ shade: RouteShade, from start: Int, to end: Int) {
            let joins = pieces.last?.end == start
            if joins, pieces[pieces.count - 1].shade == shade {
                pieces[pieces.count - 1].end = end
            } else {
                pieces.append(Piece(shade: shade, start: start, end: end, joinsPrevious: joins))
            }
        }
    }

    /// `pieces`, with each one shorter than ``minimumStretchMeters`` merged into
    /// the piece it touches whose shade is nearest its own, the longer on a tie,
    /// shortest first, so a blip never decides the color around it.
    ///
    /// Nearest rather than longest, because a steady climb either side of a
    /// threshold is two short pieces a step apart, and the level ground around
    /// them would swallow both. A piece that touches nothing keeps its color.
    private static func absorbingShort(_ pieces: [Piece], along: [Double]) -> [Piece] {
        var pieces = pieces
        func length(_ index: Int) -> Double { along[pieces[index].end] - along[pieces[index].start] }
        func neighbors(of index: Int) -> [Int] {
            [index - 1, index + 1].filter { other in
                pieces.indices.contains(other) && pieces[max(index, other)].joinsPrevious
            }
        }
        func step(_ index: Int) -> Int { pieces[index].shade.rawValue }
        while let short = pieces.indices
            .filter({ length($0) < minimumStretchMeters && !neighbors(of: $0).isEmpty })
            .min(by: { length($0) < length($1) }),
            let into = neighbors(of: short).min(by: { first, second in
                let apart = (abs(step(first) - step(short)), abs(step(second) - step(short)))
                return apart.0 != apart.1 ? apart.0 < apart.1 : length(first) > length(second)
            }) {
            let absorbed = pieces.remove(at: short)
            let kept = into < short ? into : into - 1
            if into < short {
                pieces[kept].end = absorbed.end
            } else {
                pieces[kept].start = absorbed.start
                pieces[kept].joinsPrevious = absorbed.joinsPrevious
            }
            // The piece now touches the one on absorbed's far side, maybe of its own
            // shade.
            let after = kept + 1
            if pieces.indices.contains(after), pieces[after].joinsPrevious, pieces[after].shade == pieces[kept].shade {
                pieces[kept].end = pieces.remove(at: after).end
            }
            if kept > 0, pieces[kept].joinsPrevious, pieces[kept - 1].shade == pieces[kept].shade {
                pieces[kept - 1].end = pieces.remove(at: kept).end
            }
        }
        return pieces
    }
}
