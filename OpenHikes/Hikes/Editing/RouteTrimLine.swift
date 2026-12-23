//
//  RouteTrimLine.swift
//  OpenHikes
//
//  The line a ``RouteTrimSession`` works on, measured once and off the main
//  actor.
//

import Algorithms
import CoreLocation
import Foundation
import MapKit
import OpenHikesData
import OpenHikesShared

nonisolated enum RouteTrimHandle: Sendable {
    case end
    case start

    /// See ``RouteTrim/EndPauses``.
    var endPause: RouteTrim.EndPauses {
        switch self {
        case .end: .end
        case .start: .start
        }
    }

    /// Whether a cut `meters` along a line `wholeMeters` long takes anything
    /// off this end: it has left the end, or takes off the pause on it. Asked
    /// of one end, so a view that follows one handle ignores the other.
    func isCut(at meters: Double, alongWholeOf wholeMeters: Double, takingOff pauses: RouteTrim.EndPauses) -> Bool {
        if pauses.contains(endPause) { return true }
        return switch self {
        case .start: meters > 0
        case .end: meters < wholeMeters
        }
    }
}

nonisolated extension RouteSteps.Applied {
    /// An end a step moved is an end cut, for what a save does to the clock
    /// there.
    var movedEnds: Set<RouteTrimHandle> {
        var ends: Set<RouteTrimHandle> = []
        if movesStart { ends.insert(.start) }
        if movesEnd { ends.insert(.end) }
        return ends
    }
}

nonisolated struct RouteTrimLine: Sendable {
    struct Spot: Sendable {
        let coordinate: CLLocationCoordinate2D
        /// Along the polyline MapKit draws, 0 to 1: the scale of
        /// `MKPolylineRenderer.strokeStart` and `strokeEnd`.
        let drawnFraction: Double
    }

    let applied: RouteSteps.Applied
    /// A line with any has no stretches to point at, because a step moves the
    /// ground they stood on.
    let steps: [RouteStep]
    let profile: RouteProfile
    let carriedEnds: RouteCarriedEnds
    /// `nil` for a line ``RouteShape`` gives none.
    var shape: RouteShape?
    /// Where each stretch to check is in ``route``, by its id.
    var checkRanges: [Int: ClosedRange<Int>] = [:]
    /// The answer each stretch is drawn under, by its id.
    var choices: [Int: RouteCheck.Choice] = [:]
    /// See ``RouteAssembly/Line/pieceRanges``. Empty with no stretches to
    /// check.
    var pieces: [RouteAssembly.Piece] = []
    var pieceRanges: [ClosedRange<Int>?] = []
    /// How far along the drawn polyline each point stands, 0 to 1. In map
    /// points and with a paused leg's length, because MapKit draws across it.
    let drawnFractions: [Double]

    var route: [RouteCoordinate] { applied.route }
    var distances: [Double] { profile.distances }
    var totalMeters: Double { profile.totalDistanceMeters }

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

    /// Tells apart two lines put together from the same pieces.
    static func choices(of checks: [RouteCheck]) -> [Int: RouteCheck.Choice] {
        Dictionary(checks.map { ($0.id, $0.choice) }, uniquingKeysWith: { first, _ in first })
    }

    /// In metres along the line.
    func meters(ofCheck id: Int) -> ClosedRange<Double>? {
        guard let range = checkRanges[id], distances.indices.contains(range.upperBound) else { return nil }
        return distances[range.lowerBound]...distances[range.upperBound]
    }

    /// Where the spot `distance` metres along this line is on `other`, the
    /// same pieces under other answers.
    ///
    /// - On a piece both draw alike it is the same spot, from the first point
    ///   they draw in one place (``beginsApart(piece:on:)``).
    /// - On a leg that joins two pieces it keeps its share of the leg.
    /// - Inside a stretch they draw differently it goes to the edge that keeps
    ///   the stretch whole: its beginning for a start, its finish for an end.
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

    /// Whether the two answer it differently.
    private func isRedrawn(_ piece: RouteAssembly.Piece, on other: Self) -> Bool {
        guard case .check(let id) = piece else { return false }
        return choices[id] != other.choices[id]
    }

    /// Whether this line and `other` begin piece `index` in two places. The
    /// fix it shares with the piece before is drawn where that piece left it
    /// (``RouteAssembly/isSameFix(_:_:)``), so another answer there moves it.
    /// Asked of both lines together, because one where the piece shares no
    /// point begins it on its own first point, which the other may not draw.
    private func beginsApart(piece index: Int, on other: Self) -> Bool {
        guard pieceRanges.indices.contains(index), other.pieceRanges.indices.contains(index),
              let here = pieceRanges[index]?.lowerBound, let there = other.pieceRanges[index]?.lowerBound,
              route.indices.contains(here), other.route.indices.contains(there)
        else { return false }
        return RouteGeometry.distanceMeters(from: route[here].clCoordinate, to: other.route[there].clCoordinate)
            > RouteAssembly.joinMeters
    }

    /// In metres along the line, from the piece's second point with
    /// `pastItsFirstPoint`.
    private func meters(ofPiece index: Int, pastItsFirstPoint: Bool) -> ClosedRange<Double>? {
        guard pieceRanges.indices.contains(index), var range = pieceRanges[index],
              distances.indices.contains(range.upperBound)
        else { return nil }
        if pastItsFirstPoint, range.lowerBound < range.upperBound {
            range = (range.lowerBound + 1)...range.upperBound
        }
        return distances[range.lowerBound]...distances[range.upperBound]
    }

    /// As far along `there` as `distance` is from `start` to `end`.
    private static func share(
        of distance: Double,
        from start: Double,
        to end: Double,
        on there: ClosedRange<Double>
    ) -> Double {
        guard end > start else { return there.upperBound }
        let fraction = ((distance - start) / (end - start)).clamped(to: 0...1)
        return there.lowerBound + fraction * (there.upperBound - there.lowerBound)
    }

    func coordinates(ofCheck id: Int) -> [CLLocationCoordinate2D] {
        guard let range = checkRanges[id], profile.coordinates.indices.contains(range.upperBound) else { return [] }
        return Array(profile.coordinates[range])
    }

    /// `whole` with `steps` made on it.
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

    /// Where a line that begins `meters` along this one begins: across a
    /// pause, the fix after it, as ``RouteTrim`` cuts it.
    ///
    /// - Parameter takingOffPause: whether a cut on the line's own end takes
    ///   off the pause there.
    func startSpot(at meters: Double, takingOffPause: Bool = false) -> Spot {
        // A pause on it included, as ``RouteTrim`` leaves it.
        if isLeftAlone(.start, at: meters, takingOffPause: takingOffPause), let first = profile.coordinates.first {
            return Spot(coordinate: first, drawnFraction: 0)
        }
        return spot(at: bracket(meters, for: .start))
    }

    /// Across a pause, the fix before it.
    func endSpot(at meters: Double, takingOffPause: Bool = false) -> Spot {
        if isLeftAlone(.end, at: meters, takingOffPause: takingOffPause), let last = profile.coordinates.last {
            return Spot(coordinate: last, drawnFraction: 1)
        }
        return spot(at: bracket(meters, for: .end))
    }

    /// The clock at a cut, read as the save reads it: see
    /// ``RouteTrim/time(at:between:and:of:distances:)``. `nil` where there are
    /// no times.
    func timestamp(of handle: RouteTrimHandle, at meters: Double, takingOffPause: Bool = false) -> Date? {
        if isLeftAlone(handle, at: meters, takingOffPause: takingOffPause) {
            return handle == .start ? route.first?.timestamp : route.last?.timestamp
        }
        let leg = bracket(meters, for: handle)
        let at = distances[leg.lower] + (distances[leg.upper] - distances[leg.lower]) * leg.fraction
        return RouteTrim.time(at: at, between: leg.lower, and: leg.upper, of: route, distances: distances)
    }

    /// On its own end of the line, with the pause there left.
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

    /// Of the points at one distance, either side of a pause, a start takes
    /// the last and an end the first.
    private func bracket(_ meters: Double, for handle: RouteTrimHandle) -> Bracket {
        let past = switch handle {
        case .start: distances.partitioningIndex { $0 > meters }
        case .end: distances.partitioningIndex { $0 >= meters }
        }
        let upper = min(past, distances.count - 1)
        let lower = max(upper - 1, 0)
        let length = distances[upper] - distances[lower]
        let fraction = length > 0 ? ((meters - distances[lower]) / length).clamped(to: 0...1) : 0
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

    /// How far along the line the spot nearest `coordinate` is, around
    /// `anchor`, where the dragged handle stands.
    ///
    /// A finger that crosses to the other side of a loop must not take the
    /// handle there, so the search stays inside
    /// ``RouteProfile/candidateSegmentRange(near:)``. ``continuityWeight``
    /// keeps it on its own leg of an out-and-back, whose legs lie on each
    /// other.
    func distance(nearest coordinate: CLLocationCoordinate2D, around anchor: Double) -> Double? {
        distance(
            of: coordinate,
            onLegs: profile.candidateSegmentRange(near: anchor),
            under: .greatestFiniteMagnitude
        ) { offRouteMeters, meters in
            offRouteMeters + Self.continuityWeight * abs(meters - anchor)
        }
    }

    /// How many metres nearer the finger a spot has to be, for each metre
    /// along the line from the handle.
    static let continuityWeight = 0.02

    /// Where a finger took hold of the line, anywhere on it, within `reach`
    /// metres. Of two passes over the same ground, the first.
    func distance(at coordinate: CLLocationCoordinate2D, within reach: Double) -> Double? {
        distance(of: coordinate, onLegs: profile.coordinates.indices.dropLast(), under: reach) { offRouteMeters, _ in
            offRouteMeters
        }
    }

    /// The first spot of the least `cost`, which has to be under `limit`.
    private func distance(
        of coordinate: CLLocationCoordinate2D,
        onLegs legs: Range<Int>,
        under limit: Double,
        cost: (_ offRouteMeters: Double, _ meters: Double) -> Double
    ) -> Double? {
        var best: (cost: Double, meters: Double)?
        for index in legs {
            let length = distances[index + 1] - distances[index]
            // A paused leg is no part of the line.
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

    /// Both ends of the stretch, and every point between.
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
