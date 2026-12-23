//
//  OfflineRouteCoverage.swift
//  OpenHikes
//
//  Which of the countries on offer a saved line passes through, and whether any
//  of it is in none of them.
//
//  Every walked leg is tested whole, never its ends alone: a leg of a sparse
//  line can have both ends inside a downloaded country and its middle over a
//  border. So a leg is cut wherever it meets an edge of an outline, and each
//  piece between two cuts is tested at its middle, which answers for all of it.
//  A leg that meets no edge is in the countries the one before it ended in, and
//  costs no test.
//
//  The plane is longitude by latitude, with a leg drawn straight between its
//  ends: the one
//  ``OfflineCountryManifest/Country/contains(longitude:latitude:)`` reads a
//  point in, so a piece and its middle always agree.
//
//  The leg a pause opened is not trail (``RouteBoundary``), and is not tested.
//  A lone fix between two pauses is tested as the point it is, because the
//  hiker stood there.
//

import Algorithms
import OpenHikesData
import OpenHikesShared

nonisolated struct OfflineRouteCoverage: Equatable, Sendable {
    /// In the order the line reaches them.
    var crossed: [OfflineCountryManifest.Country] = []
    /// Whether some of the line is in no country offered.
    var leavesThem = false
}

nonisolated extension OfflineRouteCoverage {
    /// How many legs are cut against one look at the outlines, at the edges
    /// within their box alone.
    static let legsPerStretch = 64

    /// What `countries` make of every walked leg of `route`, and of every lone
    /// fix in it. Throws as soon as its task is cancelled.
    init(
        walking route: [RouteCoordinate],
        through countries: [OfflineCountryManifest.Country]
    ) throws(CancellationError) {
        var walk = CoverageWalk(countries: countries)
        let points = route.map { SIMD2($0.longitude, $0.latitude) }
        for piece in route.trailRuns.pieces {
            if piece.count == 1 {
                walk.stand(at: points[piece.lowerBound])
                continue
            }
            walk.setOff()
            for legs in piece.dropLast().chunks(ofCount: Self.legsPerStretch) {
                if Task.isCancelled { throw CancellationError() }
                walk.walk(legs.flatMap { CoverageSpan.leg(from: points[$0], to: points[$0 + 1]) })
            }
        }
        self = walk.coverage
    }
}

nonisolated private struct CoverageWalk {
    let countries: [OfflineCountryManifest.Country]
    private(set) var coverage = OfflineRouteCoverage()
    private var named: Set<String> = []
    /// Whether the walk knows which countries hold where it has got to. Not
    /// before the first span of a walked run, nor past the antimeridian.
    private var knowsWhere = false
    /// Each country's edges, once one is near the line.
    private var edges: [Int: [CoverageEdge]] = [:]

    init(countries: [OfflineCountryManifest.Country]) {
        self.countries = countries
    }

    /// Starts a walked run, wherever the last one ended.
    mutating func setOff() {
        knowsWhere = false
    }

    mutating func stand(at point: SIMD2<Double>) {
        record(Array(countries.indices), at: point)
        knowsWhere = false
    }

    /// One stretch of a walked run, in order.
    mutating func walk(_ spans: [CoverageSpan]) {
        guard var box = spans.first?.box else { return }
        for span in spans.dropFirst() { box = box.union(span.box) }
        let near = countries.indices.filter { box.intersects(CoverageBox(countries[$0].bounds)) }
        let nearEdges = near.flatMap { index in edges(of: index).filter { $0.box.intersects(box) } }
        for span in spans {
            if span.startsAfresh { knowsWhere = false }
            let cuts = span.cuts(by: nearEdges)
            guard cuts.isEmpty else {
                for (start, end) in ([0.0] + cuts + [1.0]).sorted().adjacentPairs() where end > start {
                    record(near, at: span.point(at: (start + end) / 2))
                }
                continue
            }
            if !knowsWhere { record(near, at: span.point(at: 0.5)) }
        }
    }

    private mutating func record(_ candidates: [Int], at point: SIMD2<Double>) {
        let inside = candidates.filter { countries[$0].contains(longitude: point.x, latitude: point.y) }
        knowsWhere = true
        if inside.isEmpty { coverage.leavesThem = true }
        for index in inside where named.insert(countries[index].id).inserted {
            coverage.crossed.append(countries[index])
        }
    }

    /// The edges of a country's outline, and the four sides of its bounds: the
    /// two things
    /// ``OfflineCountryManifest/Country/contains(longitude:latitude:)`` asks.
    private mutating func edges(of index: Int) -> [CoverageEdge] {
        if let known = edges[index] { return known }
        let country = countries[index]
        var rings = country.outline.map { ring in
            ring.compactMap { $0.count >= 2 ? SIMD2($0[0], $0[1]) : nil }
        }
        let bounds = country.bounds
        rings.append([
            SIMD2(bounds.west, bounds.south), SIMD2(bounds.east, bounds.south),
            SIMD2(bounds.east, bounds.north), SIMD2(bounds.west, bounds.north),
        ])
        let found = rings.flatMap { ring in
            zip(ring.suffix(1) + ring, ring).compactMap { from, to in
                from == to ? nil : CoverageEdge(from: from, to: to)
            }
        }
        edges[index] = found
        return found
    }
}

/// A straight piece of a walked leg, in the outlines' plane.
nonisolated private struct CoverageSpan {
    /// How far, as a fraction, a meeting may lie beyond an end of the span or
    /// of the edge and still count: a cut too many costs one test, and a cut
    /// missed would carry a country over a border.
    static let slack = 1e-9
    /// How nearly parallel a span and an edge may be before the span is tested
    /// anyway, because rounding has made a meeting point meaningless.
    static let parallel = 1e-12

    var from: SIMD2<Double>
    var to: SIMD2<Double>
    /// Whether it starts somewhere other than where the span before it ended:
    /// past the antimeridian.
    var startsAfresh = false

    var box: CoverageBox { CoverageBox(from, to) }

    /// The leg from `start` to `end`, the short way round: cut in two at the
    /// antimeridian when it crosses it.
    static func leg(from start: SIMD2<Double>, to end: SIMD2<Double>) -> [Self] {
        let width = end.x - start.x
        guard abs(width) > 180 else { return [Self(from: start, to: end)] }
        let exit: Double = width < 0 ? 180 : -180
        let run = end.x + (width < 0 ? 360 : -360) - start.x
        let fraction = run == 0 ? 0 : (exit - start.x) / run
        let latitude = start.y + fraction * (end.y - start.y)
        return [
            Self(from: start, to: SIMD2(exit, latitude)),
            Self(from: SIMD2(-exit, latitude), to: end, startsAfresh: true),
        ]
    }

    func point(at fraction: Double) -> SIMD2<Double> {
        from + (to - from) * fraction
    }

    /// Where along the span, as fractions of it and in no order, it meets any
    /// of `edges`.
    func cuts(by edges: [CoverageEdge]) -> [Double] {
        let reach = box
        return edges.compactMap { edge in
            edge.box.intersects(reach) ? meeting(edge) : nil
        }
    }

    /// Where the span meets `edge`, or `nil` where it does not. A span parallel
    /// to an edge it may touch is cut at its start, so it is tested rather than
    /// carried.
    private func meeting(_ edge: CoverageEdge) -> Double? {
        let along = to - from
        let side = edge.to - edge.from
        let offset = edge.from - from
        let denominator = Self.cross(along, side)
        let scale = Self.length(along) * Self.length(side)
        guard abs(denominator) > Self.parallel * scale else { return 0 }
        let fraction = Self.cross(offset, side) / denominator
        let onEdge = Self.cross(offset, along) / denominator
        let reach = -Self.slack...(1 + Self.slack)
        guard reach.contains(fraction), reach.contains(onEdge) else { return nil }
        return fraction.clamped(to: 0...1)
    }

    private static func cross(_ lhs: SIMD2<Double>, _ rhs: SIMD2<Double>) -> Double {
        lhs.x * rhs.y - lhs.y * rhs.x
    }

    private static func length(_ vector: SIMD2<Double>) -> Double {
        (vector * vector).sum().squareRoot()
    }
}

/// One side of an outline, or of a country's bounds.
nonisolated private struct CoverageEdge {
    var from: SIMD2<Double>
    var to: SIMD2<Double>
    var box: CoverageBox { CoverageBox(from, to) }
}

/// A box in the outlines' plane, edges included.
nonisolated private struct CoverageBox {
    var lower: SIMD2<Double>
    var upper: SIMD2<Double>

    init(_ one: SIMD2<Double>, _ other: SIMD2<Double>) {
        lower = pointwiseMin(one, other)
        upper = pointwiseMax(one, other)
    }

    init(_ bounds: OfflineCountryManifest.Bounds) {
        self.init(SIMD2(bounds.west, bounds.south), SIMD2(bounds.east, bounds.north))
    }

    func union(_ other: Self) -> Self {
        var joined = self
        joined.lower = pointwiseMin(lower, other.lower)
        joined.upper = pointwiseMax(upper, other.upper)
        return joined
    }

    func intersects(_ other: Self) -> Bool {
        all(lower .<= other.upper) && all(other.lower .<= upper)
    }
}
