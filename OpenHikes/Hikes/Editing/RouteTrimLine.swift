//
//  RouteTrimLine.swift
//  OpenHikes
//
//  The line a visit to *Edit Route* works on, measured once and off the main
//  actor: where a cut stands on it and on the map, the clock at a cut, where
//  a finger on the map is along it, and how a spot on it maps onto the same
//  pieces put together under other answers. See ``RouteTrimSession``, whose
//  file this was part of until it outgrew it.
//

import Algorithms
import CoreLocation
import Foundation
import MapKit
import OpenHikesData

/// Which end of the line a cut is.
nonisolated enum RouteTrimHandle: Sendable {
    case end
    case start

    /// The pause on this end of the line — see ``RouteTrim/EndPauses``.
    var endPause: RouteTrim.EndPauses {
        switch self {
        case .end: .end
        case .start: .start
        }
    }

    /// Whether a cut standing `meters` along a whole line `wholeMeters` long
    /// takes anything off this end of it: it has left the end, or takes off
    /// the pause standing on it.
    ///
    /// Asked of one end at a time, so a view that follows one handle is not
    /// drawn again when the other moves.
    func isCut(at meters: Double, alongWholeOf wholeMeters: Double, takingOff pauses: RouteTrim.EndPauses) -> Bool {
        if pauses.contains(endPause) { return true }
        return switch self {
        case .start: meters > 0
        case .end: meters < wholeMeters
        }
    }
}

nonisolated extension RouteSteps.Applied {
    /// The ends of the line the steps moved. An end a step moved is an end
    /// cut, for what a save does to the clock there.
    var movedEnds: Set<RouteTrimHandle> {
        var ends: Set<RouteTrimHandle> = []
        if movesStart { ends.insert(.start) }
        if movesEnd { ends.insert(.end) }
        return ends
    }
}

/// The line a session trims, measured once, off the main actor.
nonisolated struct RouteTrimLine: Sendable {
    /// Where a cut stands on the map.
    struct Spot: Sendable {
        let coordinate: CLLocationCoordinate2D
        /// How far along the polyline MapKit draws it, 0 to 1: the scale
        /// `MKPolylineRenderer.strokeStart` and `strokeEnd` are in.
        let drawnFraction: Double
    }

    /// The line the steps leave, and what they did to its ends and its clock.
    let applied: RouteSteps.Applied
    /// The steps made on the line the pieces put together. A line with any
    /// has no stretches to point at: a step moves the ground they stood on.
    let steps: [RouteStep]
    let profile: RouteProfile
    let carriedEnds: RouteCarriedEnds
    /// Whether the line comes back to where it began, the way it came or
    /// another — see ``RouteShape``. `nil` for a line it gives no shape.
    var shape: RouteShape?
    /// Where each stretch to check is in ``route``, by its id — see
    /// ``RouteAssembly/Line``. Empty for a line with none.
    var checkRanges: [Int: ClosedRange<Int>] = [:]
    /// The answer each stretch to check is drawn under, by its id.
    var choices: [Int: RouteCheck.Choice] = [:]
    /// The pieces the line was put together from, and where each is in
    /// ``route`` — see ``RouteAssembly/Line/pieceRanges``. Empty for a line
    /// with no stretches to check.
    var pieces: [RouteAssembly.Piece] = []
    var pieceRanges: [ClosedRange<Int>?] = []
    /// How far along the drawn polyline each point stands, 0 to 1, by the
    /// length MapKit measures a polyline in: map points, a paused leg's
    /// included, since the polyline is drawn across it.
    let drawnFractions: [Double]

    var route: [RouteCoordinate] { applied.route }
    var distances: [Double] { profile.distances }
    var totalMeters: Double { profile.totalDistanceMeters }

    /// The whole line of `sources` under `assembly`, with `steps` made on
    /// it, measured.
    @concurrent
    static func measuring(
        _ sources: RouteEditSources,
        under assembly: RouteAssembly?,
        steps: [RouteStep] = []
    ) async throws(CancellationError) -> Self {
        let whole = sources.whole(under: assembly)
        var line = try await measuring(whole.route, steps: steps)
        line.choices = Self.choices(of: assembly?.checks ?? [])
        guard steps.isEmpty else { return line }
        line.checkRanges = whole.checkRanges
        line.pieces = assembly?.pieces ?? []
        line.pieceRanges = whole.pieceRanges
        return line
    }

    /// The answers `checks` stand under, by stretch: what tells two lines
    /// put together from the same pieces apart.
    static func choices(of checks: [RouteCheck]) -> [Int: RouteCheck.Choice] {
        Dictionary(checks.map { ($0.id, $0.choice) }, uniquingKeysWith: { first, _ in first })
    }

    /// The part of the line a stretch to check takes up, in metres along it.
    func meters(ofCheck id: Int) -> ClosedRange<Double>? {
        guard let range = checkRanges[id], distances.indices.contains(range.upperBound) else { return nil }
        return distances[range.lowerBound]...distances[range.upperBound]
    }

    /// Where the spot `distance` metres along this line is on `other`: the
    /// same pieces put together under other answers. A piece the two draw
    /// alike — kept ground, or a stretch answered alike — is the same ground
    /// on both from the first point the two draw in one place, so a spot
    /// there is the same spot. That is its own first point unless the two
    /// begin it apart (``beginsApart(piece:on:)``), and then its second: the
    /// first leg, like the leg joining two pieces that share no point, is
    /// not the piece's own ground, and changes with the pieces it joins, so
    /// a spot on it keeps its share of it.
    ///
    /// A spot inside a stretch the two draw differently is on no ground
    /// `other` has, so it goes to the edge of that stretch `handle` keeps it
    /// whole from: a start to its beginning, an end to its finish. Either end
    /// of the line is the same end of `other`.
    func meters(matching distance: Double, on other: Self, for handle: RouteTrimHandle) -> Double {
        if distance <= 0 { return 0 }
        if distance >= totalMeters { return other.totalMeters }
        guard choices != other.choices, pieces == other.pieces, pieceRanges.count == other.pieceRanges.count else {
            return min(distance, other.totalMeters)
        }
        var behind = (here: 0.0, there: 0.0)
        for (index, piece) in pieces.enumerated() {
            let redrawn = isRedrawn(piece, on: other)
            let pastFirst = !redrawn && beginsApart(piece: index, on: other)
            guard let here = meters(ofPiece: index, pastItsFirstPoint: pastFirst),
                  let there = other.meters(ofPiece: index, pastItsFirstPoint: pastFirst)
            else { continue }
            if distance <= here.lowerBound {
                let leg = behind.there...there.lowerBound
                return Self.share(of: distance, from: behind.here, to: here.lowerBound, on: leg)
            }
            if distance < here.upperBound {
                if redrawn { return handle == .start ? there.lowerBound : there.upperBound }
                return min(there.lowerBound + distance - here.lowerBound, there.upperBound)
            }
            behind = (here.upperBound, there.upperBound)
        }
        return Self.share(of: distance, from: behind.here, to: totalMeters, on: behind.there...other.totalMeters)
    }

    /// Whether `piece` is a stretch this line and `other` answer differently.
    private func isRedrawn(_ piece: RouteAssembly.Piece, on other: Self) -> Bool {
        guard case .check(let id) = piece else { return false }
        return choices[id] != other.choices[id]
    }

    /// Whether this line and `other` begin piece `index` in two places. A
    /// piece drawn alike can: the fix it shares with the piece before it is
    /// drawn where that piece left it (see ``RouteAssembly/isSameFix(_:_:)``),
    /// so a stretch before it answered differently moves it — on one line,
    /// or on both. At a fix the walk resumed at the piece draws it itself
    /// (``RouteAssembly/isResumedAt(_:_:)``), and a paused leg's last point
    /// moves with the answer after it, over no distance. Asked of the two
    /// lines together, because a line where it
    /// shares no point begins it on its own first point, which the other may
    /// not draw at all. Joined by place, as a 1.7 build joined them
    /// (``RouteAssembly/Join/place``), a point two pieces share stands where
    /// both draw it, so the piece begins in one place on both whichever of
    /// them shares it.
    private func beginsApart(piece index: Int, on other: Self) -> Bool {
        guard pieceRanges.indices.contains(index), other.pieceRanges.indices.contains(index),
              let here = pieceRanges[index]?.lowerBound, let there = other.pieceRanges[index]?.lowerBound,
              route.indices.contains(here), other.route.indices.contains(there)
        else { return false }
        return RouteGeometry.distanceMeters(from: route[here].clCoordinate, to: other.route[there].clCoordinate)
            > RouteAssembly.joinMeters
    }

    /// The part of the line one of ``pieces`` takes up, in metres along it,
    /// from its second point with `pastItsFirstPoint` — see
    /// ``meters(matching:on:for:)``.
    private func meters(ofPiece index: Int, pastItsFirstPoint: Bool) -> ClosedRange<Double>? {
        guard pieceRanges.indices.contains(index), var range = pieceRanges[index],
              distances.indices.contains(range.upperBound)
        else { return nil }
        if pastItsFirstPoint, range.lowerBound < range.upperBound {
            range = (range.lowerBound + 1)...range.upperBound
        }
        return distances[range.lowerBound]...distances[range.upperBound]
    }

    /// The spot on `there` that is as far along it as `distance` is from
    /// `start` to `end`.
    private static func share(
        of distance: Double,
        from start: Double,
        to end: Double,
        on there: ClosedRange<Double>
    ) -> Double {
        guard end > start else { return there.upperBound }
        let fraction = min(max((distance - start) / (end - start), 0), 1)
        return there.lowerBound + fraction * (there.upperBound - there.lowerBound)
    }

    /// The points a stretch to check is drawn with.
    func coordinates(ofCheck id: Int) -> [CLLocationCoordinate2D] {
        guard let range = checkRanges[id], profile.coordinates.indices.contains(range.upperBound) else { return [] }
        return Array(profile.coordinates[range])
    }

    /// `whole` with `steps` made on it, measured.
    @concurrent
    static func measuring(
        _ whole: [RouteCoordinate],
        steps: [RouteStep] = []
    ) async throws(CancellationError) -> Self {
        assertOffMainThread("A route is measured for trimming off the main thread")
        let stepped = RouteSteps.applying(steps, to: whole)
        let measured = try RouteProfile.cancellable(route: stepped.route)
        let carried = RouteCarriedEnds.found(in: stepped.route, distances: measured.distances)
        guard !Task.isCancelled else { throw CancellationError() }
        return Self(
            applied: stepped,
            steps: steps,
            profile: measured,
            carriedEnds: carried,
            shape: RouteShape.of(route: stepped.route),
            drawnFractions: Self.drawnFractions(of: measured.coordinates)
        )
    }

    private static func drawnFractions(of coordinates: [CLLocationCoordinate2D]) -> [Double] {
        var lengths: [Double] = []
        lengths.reserveCapacity(coordinates.count)
        var cumulative = 0.0
        var previous: MKMapPoint?
        for coordinate in coordinates {
            let point = MKMapPoint(coordinate)
            if let previous { cumulative += hypot(point.x - previous.x, point.y - previous.y) }
            lengths.append(cumulative)
            previous = point
        }
        guard cumulative > 0 else { return lengths }
        return lengths.map { $0 / cumulative }
    }

    /// Where a line that begins `meters` along this one begins. Across a
    /// pause that is the fix after it, as ``RouteTrim`` cuts it.
    ///
    /// - Parameter takingOffPause: whether a cut on the line's own first
    ///   point takes off the pause after it — see ``RouteTrim/EndPauses``.
    func startSpot(at meters: Double, takingOffPause: Bool = false) -> Spot {
        // An end left alone is the line's own first point, a pause on it
        // included, as ``RouteTrim`` leaves it.
        if isLeftAlone(.start, at: meters, takingOffPause: takingOffPause), let first = profile.coordinates.first {
            return Spot(coordinate: first, drawnFraction: 0)
        }
        return spot(at: bracket(meters, for: .start))
    }

    /// Where a line that ends `meters` along this one ends: across a pause,
    /// the fix before it.
    func endSpot(at meters: Double, takingOffPause: Bool = false) -> Spot {
        if isLeftAlone(.end, at: meters, takingOffPause: takingOffPause), let last = profile.coordinates.last {
            return Spot(coordinate: last, drawnFraction: 1)
        }
        return spot(at: bracket(meters, for: .end))
    }

    /// The clock at a cut `meters` along the line, read off the stamped
    /// points either side of it as the save reads it, or `nil` where there
    /// are none — see ``RouteTrim/time(at:between:and:of:distances:)``. An
    /// end left alone is its own point's, as the hike's *Duration* reads it.
    func timestamp(of handle: RouteTrimHandle, at meters: Double, takingOffPause: Bool = false) -> Date? {
        if isLeftAlone(handle, at: meters, takingOffPause: takingOffPause) {
            return handle == .start ? route.first?.timestamp : route.last?.timestamp
        }
        let leg = bracket(meters, for: handle)
        let at = distances[leg.lower] + (distances[leg.upper] - distances[leg.lower]) * leg.fraction
        return RouteTrim.time(at: at, between: leg.lower, and: leg.upper, of: route, distances: distances)
    }

    /// Whether a cut `meters` along the line is no cut at all: it stands on
    /// its own end of the line, and leaves the pause there.
    private func isLeftAlone(_ handle: RouteTrimHandle, at meters: Double, takingOffPause: Bool) -> Bool {
        guard !takingOffPause else { return false }
        return switch handle {
        case .start: meters <= 0
        case .end: meters >= totalMeters
        }
    }

    /// The leg a cut falls on, and how far along it.
    private struct Bracket {
        let lower: Int
        let upper: Int
        let fraction: Double
    }

    /// Of the points standing at one distance, either side of a pause, a
    /// start takes the last and an end the first — see ``RouteTrim``.
    private func bracket(_ meters: Double, for handle: RouteTrimHandle) -> Bracket {
        let past = switch handle {
        case .start: distances.partitioningIndex { $0 > meters }
        case .end: distances.partitioningIndex { $0 >= meters }
        }
        let upper = min(past, distances.count - 1)
        let lower = max(upper - 1, 0)
        let length = distances[upper] - distances[lower]
        let fraction = length > 0 ? min(max((meters - distances[lower]) / length, 0), 1) : 0
        return Bracket(lower: lower, upper: upper, fraction: fraction)
    }

    private func spot(at leg: Bracket) -> Spot {
        Spot(
            coordinate: RouteGeometry.interpolate(
                from: profile.coordinates[leg.lower],
                to: profile.coordinates[leg.upper],
                fraction: leg.fraction
            ),
            drawnFraction: drawnFractions[leg.lower]
                + (drawnFractions[leg.upper] - drawnFractions[leg.lower]) * leg.fraction
        )
    }

    /// How far along the line the spot nearest `coordinate` is, looking only
    /// around `anchor`, where the handle being dragged stands.
    ///
    /// A handle slides along its line, so a finger that crosses to the other
    /// side of a loop must not take it there: the search stays inside
    /// ``RouteProfile/candidateSegmentRange(near:)``, and inside it a spot
    /// further along the line has to be nearer the finger to win, by
    /// ``continuityWeight``. That is what keeps the handle on its own leg of
    /// an out-and-back, whose two legs lie on top of each other.
    func distance(nearest coordinate: CLLocationCoordinate2D, around anchor: Double) -> Double? {
        distance(
            of: coordinate,
            onLegs: profile.candidateSegmentRange(near: anchor),
            under: .greatestFiniteMagnitude
        ) { offRouteMeters, meters in
            offRouteMeters + Self.continuityWeight * abs(meters - anchor)
        }
    }

    /// How many metres nearer the finger a spot has to be for each metre
    /// further along the line it is from the handle.
    static let continuityWeight = 0.02

    /// How far along the line the spot nearest `coordinate` is, anywhere on
    /// it, when that spot is within `reach` metres: where a finger took hold
    /// of the line. Of two passes over the same ground, the first.
    func distance(at coordinate: CLLocationCoordinate2D, within reach: Double) -> Double? {
        distance(of: coordinate, onLegs: profile.coordinates.indices.dropLast(), under: reach) { offRouteMeters, _ in
            offRouteMeters
        }
    }

    /// How far along the line the best of the spots nearest `coordinate` on
    /// each of `legs` is: the first of the least `cost`, which has to be under
    /// `limit`.
    ///
    /// - Parameter cost: of a spot, by how far `coordinate` is off it and how
    ///   far along the line it is.
    private func distance(
        of coordinate: CLLocationCoordinate2D,
        onLegs legs: Range<Int>,
        under limit: Double,
        cost: (_ offRouteMeters: Double, _ meters: Double) -> Double
    ) -> Double? {
        var best: (cost: Double, meters: Double)?
        for index in legs {
            let length = distances[index + 1] - distances[index]
            // A paused leg is no part of the line — see ``RouteBoundary``.
            guard length > 0 else { continue }
            let projection = RouteGeometry.project(
                coordinate,
                onSegmentFrom: profile.coordinates[index],
                to: profile.coordinates[index + 1]
            )
            let meters = distances[index] + projection.fraction * length
            let spotCost = cost(projection.offRouteMeters, meters)
            if spotCost < best?.cost ?? limit { best = (spotCost, meters) }
        }
        return best?.meters
    }

    /// The ground of a stretch of the line: the spot it begins at, every
    /// point inside it, and the spot it ends at.
    func coordinates(between stretch: ClosedRange<Double>) -> [CLLocationCoordinate2D] {
        guard let from = profile.coordinate(atDistance: stretch.lowerBound),
              let to = profile.coordinate(atDistance: stretch.upperBound)
        else { return [] }
        let inside = profile.coordinates.indices.filter { index in
            distances[index] > stretch.lowerBound && distances[index] < stretch.upperBound
        }
        return [from] + inside.map { profile.coordinates[$0] } + [to]
    }
}
