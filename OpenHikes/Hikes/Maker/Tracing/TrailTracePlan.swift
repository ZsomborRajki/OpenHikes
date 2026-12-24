//
//  TrailTracePlan.swift
//  OpenHikes
//
//  What a drawn line adds to the route: its stops, and the way to each.
//
//  By the owner's rule, the stops are **where the line begins and ends, and
//  the named places it passes between**, not its bends.
//
//  **The way between two stops is the line drawn, not the router's**, which
//  would be the shortest. So a stretch along mapped paths goes with its stop
//  as the way *chosen* (``TrailLegChoice``). A stretch with no path under it
//  becomes stops at the points that keep its shape, and the maker asks the
//  router about each. So does a whole stroke where no graph can be read.
//
//  A long way and a loop get more stops: see ``maximumLegMeters`` and
//  ``loopCuts(_:along:atLeast:)``.
//
//  **A way run on to a pin far from it says so.** A line begun on a pin or
//  brought to one is joined to it by a straight connector, which can be
//  hundreds of metres. Past ``maximumJoinMeters`` nobody checked that it can
//  be walked (``TrailTraceStop/hasUncheckedAccess``).
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

/// One point a drawn line puts on the route.
nonisolated struct TrailTraceStop: Equatable, Sendable {
    var coordinate: RouteCoordinate
    /// The place the line passes here, or empty for one ``TrailStopNamer``
    /// names.
    var name: String
    /// The drawn way here from the stop before, both ends included, or empty
    /// for a stretch the router is asked about.
    var way: [RouteCoordinate] = []
    /// Whether ``way`` reaches a pin over a connector too long to take as
    /// walked.
    var hasUncheckedAccess = false

    /// Runs the drawn way on from the pin it was begun at, or to the pin it was
    /// brought to. A stretch with no drawn way stays the router's.
    mutating func run(from start: RouteCoordinate? = nil, to end: RouteCoordinate? = nil) {
        guard let first = way.first, let last = way.last else { return }
        for (pin, joint) in [(start, first), (end, last)] {
            guard let pin else { continue }
            let connector = RouteGeometry.distanceMeters(from: pin.clCoordinate, to: joint.clCoordinate)
            if connector > TrailTracePlan.maximumJoinMeters { hasUncheckedAccess = true }
        }
        way = ([start].compacted() + way + [end].compacted()).removingRepeats()
    }
}

/// What one drawn line adds to the route.
nonisolated struct TrailTraceRoute: Equatable, Sendable {
    var stops: [TrailTraceStop]
    /// Whether the line came round to where the route begins. The last of
    /// ``stops`` is then the point before the way back.
    var returnsToStart = false
    /// The drawn way back to the start, or empty for one the router is asked
    /// about.
    var wayBack: [RouteCoordinate] = []
    /// ``TrailTraceStop/hasUncheckedAccess``, of the way back.
    var wayBackHasUncheckedAccess = false

    static let nothing = Self(stops: [])
}

/// What a drawn line was found to be: its stretches and the places it passes.
///
/// Not a route yet: the hiker can change the route while the line's paths are
/// being found, so where the two join is read in the turn the line is put there
/// (``TrailDraft/settleFoundLines()``).
nonisolated struct TrailTrace: Sendable {
    var pieces: [TrailTracePiece]
    /// The places the line passes, each measured along
    /// ``TrailTracePlan/line(of:)``.
    var passed: [TrailPlaceRow] = []

    /// The stroke with no path looked for: the stops it passes.
    static func loose(_ stroke: TrailStroke) -> Self {
        Self(pieces: TrailStrokeMatcher.loose(stroke))
    }

    /// The stroke as the one way it was drawn, which stands on the route while
    /// its paths are found (``TrailDraft/hold(_:)``).
    static func asDrawn(_ stroke: TrailStroke) -> Self {
        Self(pieces: [TrailTracePiece(coordinates: stroke.coordinates.removingRepeats(), isMatched: true)])
    }

    /// The stops the line puts on a route it meets at `ends`.
    func route(between ends: TrailTraceEnds) -> TrailTraceRoute {
        TrailTracePlan.route(for: pieces, passing: passed, between: ends)
    }
}

/// The route's ends a drawn line was begun from or brought to. It runs between
/// them, and puts no stop of its own beside one.
nonisolated struct TrailTraceEnds: Equatable, Sendable {
    /// How many points the route has before the line is added.
    var pointsBefore = 0
    /// The route's last point, for a line begun on it.
    var start: RouteCoordinate?
    /// The route's only point, a destination with its start open, for a line
    /// brought to it.
    var destination: RouteCoordinate?
    /// The route's first point, for a line brought round to it. On a route that
    /// already returns there, only for one begun on its last point.
    var loopStart: RouteCoordinate?
    /// Whether the line ends where it began, on a route with no point yet.
    var closesOnItself = false

    var closesLoop: Bool { loopStart != nil || closesOnItself }

    /// A line on a route it neither begins from nor is brought to.
    static let apart = Self()
}

nonisolated enum TrailTracePlan {
    /// The longest drawn way kept between two stops. A longer one is cut into
    /// equal stretches, because a chosen way is laid over the router's answer
    /// and the router answers no leg past
    /// ``OverpassTrailLegRouter/maximumLegMeters``: the next launch would draw
    /// it under a refusal.
    static let maximumLegMeters: Double = 8000
    /// The least two stops are apart along the line. A place this close behind
    /// another is passed, not stopped at.
    static let minimumPlaceGapMeters: Double = 200
    /// The most places one line stops at, thinned evenly past it, so that a
    /// line through a village is not a list of its benches.
    static let maximumPlaceStops = 10
    /// The longest connector a drawn way is run on to a pin by without a word:
    /// how far a stop may be from the route a router gives it.
    static let maximumJoinMeters = DirectionsTrailLegRouter.endpointToleranceMeters

    /// The pieces end to end, each joint once: the line the places are looked
    /// for along.
    static func line(of pieces: [TrailTracePiece]) -> [RouteCoordinate] {
        pieces.flatMap(\.coordinates).removingRepeats()
    }

    /// The stops `pieces` put on the route.
    ///
    /// - Parameter passed: the places the line passes, measured along
    ///   ``line(of:)``. Only the named ones on the line itself are stopped at.
    /// - Parameter ends: what the line was begun from or brought to.
    static func route(
        for pieces: [TrailTracePiece],
        passing passed: [TrailPlaceRow] = [],
        between ends: TrailTraceEnds = .apart
    ) -> TrailTraceRoute {
        let drawn = pieces.filter { $0.coordinates.count > 1 }
        guard let first = drawn.first?.coordinates.first else { return .nothing }
        let lines = drawn.map { TrailStrokeLine($0.coordinates) }
        // How far along the whole line each piece begins, and last, how long
        // the line is.
        let offsets = lines.reductions(0) { $0 + $1.lengthMeters }
        let total = offsets.last ?? 0
        var cuts = stopPlaces(among: passed, along: total)
        if ends.closesLoop {
            // The line's own first point counts unless it is the route's last.
            let held = ends.pointsBefore + (ends.start == nil ? 1 : 0)
            cuts = loopCuts(cuts, along: total, atLeast: TrailDraft.fewestPointsInALoop - held)
        }

        var stops = [TrailTraceStop(coordinate: first, name: "")]
        for ((piece, line), offset) in zip(zip(drawn, lines), offsets) {
            if piece.isMatched {
                let inside = cuts
                    .filter { $0.meters > offset && $0.meters < offset + line.lengthMeters }
                    .map { PlaceCut(name: $0.name, meters: $0.meters - offset) }
                stops.append(contentsOf: matchedStops(along: line, cutAt: inside))
            } else {
                stops.append(contentsOf: piece.coordinates.dropFirst().map { coordinate in
                    TrailTraceStop(coordinate: coordinate, name: "")
                })
            }
        }
        return joined(TrailTraceRoute(stops: stops), to: ends)
    }
}

// MARK: - Places

nonisolated extension TrailTracePlan {
    /// A place the line stops at, and how far along the line it is.
    struct PlaceCut: Equatable, Sendable {
        var name: String
        var meters: Double
    }

    /// The places a line `total` long stops at, in walking order: the named
    /// ones, on the line (``TrailPlaceRow/isOnTheLine``), and apart.
    ///
    /// The first met wins the ground behind it, as far as
    /// ``minimumPlaceGapMeters`` or an even share of the line, whichever is
    /// more. The line's two ends win theirs, because each is a stop already and
    /// takes the name of the place beside it. A brook crossed twice is not said
    /// twice running.
    static func stopPlaces(among passed: [TrailPlaceRow], along total: Double) -> [PlaceCut] {
        let gap = max(minimumPlaceGapMeters, total / Double(maximumPlaceStops + 1))
        var kept: [PlaceCut] = []
        let onLine = passed
            .filter { !$0.place.name.isEmpty && $0.isOnTheLine }
            .compactMap { row in
                row.anchor.map { PlaceCut(name: row.place.name, meters: $0.distanceAlongRouteMeters) }
            }
            .sorted { $0.meters < $1.meters }
        for cut in onLine {
            guard cut.meters >= gap, cut.meters <= total - gap,
                  cut.meters - (kept.last?.meters ?? -.infinity) >= gap,
                  cut.name != kept.last?.name else { continue }
            kept.append(cut)
        }
        return kept
    }

    /// `cuts` with at least `count` points among them, for a loop, which needs
    /// three points. A line with no place on it is cut evenly, and one with too
    /// few in the middle of its widest stretch.
    static func loopCuts(_ cuts: [PlaceCut], along total: Double, atLeast count: Int) -> [PlaceCut] {
        guard cuts.count < count, total > 0 else { return cuts }
        guard !cuts.isEmpty else {
            return (1...count).map { PlaceCut(name: "", meters: total * Double($0) / Double(count + 1)) }
        }
        var cuts = cuts
        while cuts.count < count {
            let marks = [0] + cuts.map(\.meters) + [total]
            guard let widest = marks.adjacentPairs().max(by: { $0.1 - $0.0 < $1.1 - $1.0 }) else { break }
            let middle = (widest.0 + widest.1) / 2
            // The cuts are in walking order, and stay so.
            cuts.insert(PlaceCut(name: "", meters: middle), at: cuts.partitioningIndex { $0.meters > middle })
        }
        return cuts
    }
}

// MARK: - Stops

nonisolated private extension TrailTracePlan {
    /// The stops one matched stretch adds: one at each cut, one at its end, and
    /// as many between as keep every way under ``maximumLegMeters``.
    static func matchedStops(along line: TrailStrokeLine, cutAt cuts: [PlaceCut]) -> [TrailTraceStop] {
        var stops: [TrailTraceStop] = []
        var from = 0.0
        for cut in cuts + [PlaceCut(name: "", meters: line.lengthMeters)] {
            let length = cut.meters - from
            let parts = max(1, Int((length / maximumLegMeters).rounded(.up)))
            for part in 1...parts {
                let start = from + length * Double(part - 1) / Double(parts)
                let end = part == parts ? cut.meters : from + length * Double(part) / Double(parts)
                let way = line.stretch(from: start, to: end)
                guard let last = way.last, way.count > 1 else { continue }
                stops.append(TrailTraceStop(coordinate: last, name: part == parts ? cut.name : "", way: way))
            }
            from = cut.meters
        }
        return stops
    }

    /// `route` run between the ends it was drawn between.
    static func joined(_ route: TrailTraceRoute, to ends: TrailTraceEnds) -> TrailTraceRoute {
        var route = route
        if let start = ends.start, route.stops.count > 1 {
            // The line's own first stop is the route's last point.
            route.stops.removeFirst()
            route.stops[0].run(from: start)
        }
        if let destination = ends.destination, let last = route.stops.indices.last, last > 0 {
            route.stops[last].coordinate = destination
            route.stops[last].run(to: destination)
        }
        guard ends.closesLoop, var closing = route.stops.last,
              let loopStart = ends.loopStart ?? route.stops.first?.coordinate else { return route }
        // A loop's points once the line's last becomes the way back.
        let pointsLeft = ends.pointsBefore + route.stops.count - 1
        guard pointsLeft >= TrailDraft.fewestPointsInALoop else { return route }
        route.stops.removeLast()
        route.returnsToStart = true
        closing.run(to: loopStart)
        route.wayBack = closing.way
        route.wayBackHasUncheckedAccess = closing.hasUncheckedAccess
        return route
    }
}
