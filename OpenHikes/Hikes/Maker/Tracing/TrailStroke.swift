//
//  TrailStroke.swift
//  OpenHikes
//
//  A line a hiker drew on the maker's map with a finger, and the geometry
//  every reader of one shares.
//
//  The maker's other way in is a point at a time: a press drops a pin, and
//  *Add Stop* joins it to the route. Drawing is the same route said in one
//  gesture. The finger goes where the walk should go, and when it lifts, the
//  line it left is put onto the paths under it (``TrailStrokeMatcher``) and
//  becomes stops and the ways between them (``TrailTracePlan``).
//
//  ## A stroke carries its own reach
//
//  How far a finger can be from the path it means is a distance on the
//  screen, and what that is on the ground depends on the zoom it was drawn
//  at: a few metres over a village, hundreds over a valley. So the map
//  measures it once, as the finger lifts, and the stroke carries it in
//  metres. Everything after that (the candidates a spot is given, how far
//  apart the stroke is sampled, what a loose stretch is simplified to) is
//  read off the one figure, and nothing downstream knows there was a screen.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

/// One stroke of the finger: where it went, and how far from it a path may
/// run and still be the one it was drawn along.
nonisolated struct TrailStroke: Equatable, Sendable {
    /// The least a reach is taken as. A stroke drawn zoomed all the way in
    /// has a thumb a few metres wide, narrower than a mapped path is from
    /// the ground it describes.
    static let minimumReachMeters: Double = 25
    /// The widest reach a stroke is put onto paths with. Past this the map
    /// is too wide for a finger to mean one path rather than the next, so
    /// the stroke is kept as the stops it passes (``followsPaths``), and the
    /// hiker zooms in to draw along a path.
    static let maximumReachMeters: Double = 400

    /// ``RouteCoordinate`` rather than MapKit's coordinate for the reason
    /// ``TrailLegEnds`` gives: this is compared and sent.
    var coordinates: [RouteCoordinate]
    private(set) var reachMeters: Double

    init(coordinates: [RouteCoordinate], reachMeters: Double) {
        self.coordinates = coordinates
        self.reachMeters = reachMeters.isFinite ? max(reachMeters, Self.minimumReachMeters) : Self.minimumReachMeters
    }

    init(_ coordinates: [CLLocationCoordinate2D], reachMeters: Double) {
        self.init(coordinates: coordinates.map(RouteCoordinate.init), reachMeters: reachMeters)
    }

    /// Whether the stroke was drawn close enough for a path to be told from
    /// its neighbours — see ``maximumReachMeters``.
    var followsPaths: Bool { reachMeters <= Self.maximumReachMeters }

    /// How long the finger's line is.
    var lengthMeters: Double {
        RouteGeometry.lengthMeters(of: coordinates.map(\.clCoordinate))
    }

    /// Whether the stroke is long enough to be a line at all: a touch that
    /// barely moved is a tap that slipped, and adds nothing.
    var isALine: Bool { coordinates.count > 1 && lengthMeters >= reachMeters }
}

/// A line measured once, so spots along it are found without walking it
/// again for each.
nonisolated struct TrailStrokeLine: Sendable {
    let coordinates: [RouteCoordinate]
    /// How far along the line each coordinate is, the first at zero.
    let distances: [Double]

    init(_ coordinates: [RouteCoordinate]) {
        self.coordinates = coordinates
        distances = Array(
            coordinates.adjacentPairs()
                .map { RouteGeometry.distanceMeters(from: $0.clCoordinate, to: $1.clCoordinate) }
                .reductions(0, +)
        )
    }

    var lengthMeters: Double { distances.last ?? 0 }

    /// The spot `meters` along the line: a coordinate of its own where one
    /// stands there, and otherwise the point between the two either side.
    ///
    /// The same distance always answers the same coordinate, which is what
    /// lets two stretches cut at one distance share their joint exactly.
    func coordinate(at meters: Double) -> RouteCoordinate? {
        guard let first = coordinates.first, let last = coordinates.last else { return nil }
        if meters <= 0 { return first }
        if meters >= lengthMeters { return last }
        let next = distances.partitioningIndex { $0 >= meters }
        guard next > 0, next < coordinates.count else { return last }
        if distances[next] == meters { return coordinates[next] }
        let span = distances[next] - distances[next - 1]
        guard span > 0 else { return coordinates[next] }
        return RouteCoordinate(
            RouteGeometry.interpolate(
                from: coordinates[next - 1].clCoordinate,
                to: coordinates[next].clCoordinate,
                fraction: (meters - distances[next - 1]) / span
            )
        )
    }

    /// The line between two distances along it, both ends included.
    func stretch(from start: Double, to end: Double) -> [RouteCoordinate] {
        guard let first = coordinate(at: start), let last = coordinate(at: end), start < end else { return [] }
        let inside = zip(coordinates, distances)
            .filter { $0.1 > start && $0.1 < end }
            .map(\.0)
        return ([first] + inside + [last]).removingRepeats()
    }
}

nonisolated enum TrailStrokeGeometry {
    /// How much wider the tolerance is made each time a line still has too
    /// many points: half as wide again, so a line many times over its limit
    /// gets there in a few passes without overshooting by much.
    static let toleranceStep = 1.5

    /// `line` as spots `spacing` apart along it, its first and its last kept
    /// as they are, and no more than `limit` of them: a longer line is
    /// sampled further apart instead.
    static func resampled(
        _ line: [CLLocationCoordinate2D],
        every spacing: Double,
        limit: Int
    ) -> [CLLocationCoordinate2D] {
        let measured = TrailStrokeLine(line.map(RouteCoordinate.init))
        guard measured.coordinates.count > 1, measured.lengthMeters > 0, spacing > 0, limit > 1 else {
            return line.count > 1 ? [line[0]] : line
        }
        let pieces = min(max(1, Int((measured.lengthMeters / spacing).rounded())), limit - 1)
        let step = measured.lengthMeters / Double(pieces)
        return (0...pieces).compactMap { index in
            measured.coordinate(at: step * Double(index))?.clCoordinate
        }
    }

    /// `line` with the points it does not need: Douglas and Peucker's
    /// reduction, keeping every point further than `tolerance` from the line
    /// through the points kept either side of it. The two ends always stay.
    static func simplified(
        _ line: [CLLocationCoordinate2D],
        tolerance: Double
    ) -> [CLLocationCoordinate2D] {
        guard line.count > 2 else { return line }
        var keeps = [Bool](repeating: false, count: line.count)
        keeps[0] = true
        keeps[line.count - 1] = true
        var spans = [(0, line.count - 1)]
        while let (first, last) = spans.popLast() {
            guard last - first > 1 else { continue }
            var farthest = first
            var reach = tolerance
            for index in (first + 1)..<last {
                let off = RouteGeometry.project(line[index], onSegmentFrom: line[first], to: line[last])
                    .offRouteMeters
                if off > reach {
                    reach = off
                    farthest = index
                }
            }
            guard farthest != first else { continue }
            keeps[farthest] = true
            spans.append((first, farthest))
            spans.append((farthest, last))
        }
        return zip(line, keeps).filter(\.1).map(\.0)
    }

    /// ``simplified(_:tolerance:)`` to no more than `limit` points, widening
    /// the tolerance until the line fits.
    static func simplified(
        _ line: [CLLocationCoordinate2D],
        tolerance: Double,
        limit: Int
    ) -> [CLLocationCoordinate2D] {
        var loosened = tolerance
        var reduced = simplified(line, tolerance: loosened)
        while reduced.count > max(limit, 2), loosened.isFinite, loosened > 0 {
            loosened *= toleranceStep
            reduced = simplified(line, tolerance: loosened)
        }
        return reduced
    }
}

nonisolated extension [RouteCoordinate] {
    /// The same points with none said twice in a row.
    func removingRepeats() -> Self {
        reduce(into: []) { kept, coordinate in
            if kept.last != coordinate { kept.append(coordinate) }
        }
    }
}
