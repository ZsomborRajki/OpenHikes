//
//  TrailDraft+Tracing.swift
//  OpenHikes
//
//  Where a drawn line joins the route, and its stops put on it: **onto the
//  end of the route**, as a stop goes (`TrailStopPlacement.swift`), and in a
//  loop before the way back.
//
//  **A line drawn from the route, or to it, joins it.** One begun within its
//  own reach of the route's last point runs from that point, and one that
//  ends within reach of the first closes the loop. On a loop, a line from its
//  last point to its first replaces the way back.
//
//  **A line is on the route from the moment the finger lifts**, as it was
//  drawn (``TrailDraft/hold(_:)``), because finding its paths can take
//  seconds and nothing waits. What it came to then takes its place
//  (``TrailDraft/settleFoundLines()``), **joined to the route as the route is
//  by then**. Every line still held comes off for that turn, newest first, and
//  goes back oldest first, because each was drawn onto the one before.
//
//  **A line the hiker has changed is theirs**, and so is one whose
//  surroundings they changed: it is replaced only while its stops and its legs
//  stand where it put them (``TrailDraft/standing(_:)``). Otherwise it stays
//  as it is, and its legs are asked of the router.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

extension TrailDraft {
    /// How long a stroke has to be, in reaches, to end where it began and be a
    /// loop and not a slip of the finger.
    static let fewestReachesInADrawnLoop: Double = 6

    /// The ends of this route that `stroke` was begun from or brought to.
    func traceEnds(for stroke: TrailStroke) -> TrailTraceEnds {
        var ends = TrailTraceEnds(pointsBefore: waypoints.count)
        guard let first = stroke.coordinates.first, let last = stroke.coordinates.last else { return ends }
        let reach = stroke.reachMeters
        func meets(_ spot: RouteCoordinate, _ point: RouteCoordinate) -> Bool {
            RouteGeometry.distanceMeters(from: spot.clCoordinate, to: point.clCoordinate) <= reach
        }
        let goesRound = stroke.lengthMeters >= reach * Self.fewestReachesInADrawnLoop
        guard let routeStart = waypoints.first?.routeCoordinate,
              let routeEnd = waypoints.last?.routeCoordinate else {
            ends.closesOnItself = goesRound && meets(first, last)
            return ends
        }
        if waypoints.count == 1 {
            // Round from the one point and back to it is a loop. Otherwise the
            // line goes on from it, or arrives at it.
            if meets(first, routeEnd), !startIsOpen {
                ends.start = routeEnd
                if goesRound, meets(last, routeStart) { ends.loopStart = routeStart }
            } else if meets(last, routeEnd) {
                ends.destination = routeEnd
            }
            return ends
        }
        if meets(first, routeEnd) { ends.start = routeEnd }
        if meets(last, routeStart), !returnsToStart || ends.start != nil { ends.loopStart = routeStart }
        return ends
    }

    /// Puts a line on the route as it was drawn, to stand there until its paths
    /// are found.
    func hold(_ stroke: TrailStroke) {
        hold(stroke, inPlaceOf: nil)
    }

    /// Writes down what a line was found to be, for ``settleFoundLines()``.
    /// Nothing for one no longer held.
    func receive(_ trace: TrailTrace, forLine id: TrailHeldLine.ID) {
        guard let index = heldLines.firstIndex(where: { $0.id == id }) else { return }
        heldLines[index].found = trace
    }

    /// Forgets what the lines still held were found to be.
    func forgetFoundLines() {
        for index in heldLines.indices { heldLines[index].found = nil }
    }

    /// Puts what the held lines were found to be on the route, in place of each
    /// as it was drawn. Lets go of every line the hiker has changed.
    func settleFoundLines() {
        relayHeldLines(\.found)
    }

    /// Gives up on the paths of every line still held, and keeps each as the
    /// stops it passes, so that a drawing the maker closes on reopens on its
    /// shape.
    func settleHeldLinesAsDrawn() {
        relayHeldLines { .loose($0.stroke) }
    }

    /// Takes every held line up and puts each down again, oldest first: as what
    /// `found` says it came to, or held as it was where that is `nil`.
    private func relayHeldLines(_ found: (TrailHeldLine) -> TrailTrace?) {
        // A loop the hiker closed is theirs, and outlives the moment its points
        // are too few for one. Closed again after each line, so the next meets
        // the loop it was drawn onto. So is a loop closed by a line that is
        // theirs by now.
        let wasReturning = returnsToStart
        let lifted = liftHeldLines()
        let hasOwnLoop = wasReturning && !lifted.contains(where: \.closedLoop)
        for line in lifted {
            if let trace = found(line) {
                let ends = traceEnds(for: line.stroke)
                let route = trace.route(between: ends)
                // A drawn line is never taken off the route for having come to
                // nothing.
                let kept = route == .nothing ? TrailTrace.loose(line.stroke).route(between: ends) : route
                place(kept, waiting: false, inPlaceOf: line)
            } else {
                hold(line.stroke, inPlaceOf: line)
            }
            if hasOwnLoop { setReturnsToStart(true) }
        }
    }

    private func hold(_ stroke: TrailStroke, inPlaceOf old: TrailHeldLine?) {
        let wasReturning = returnsToStart
        let startWasOpen = startIsOpen
        let route = TrailTrace.asDrawn(stroke).route(between: traceEnds(for: stroke))
        guard let put = place(route, waiting: true, inPlaceOf: old) else { return }
        heldLines.append(
            TrailHeldLine(
                id: old?.id ?? UUID(),
                stroke: stroke,
                points: put.points,
                isAtStart: put.goesFirst,
                closedLoop: returnsToStart && !wasReturning,
                startWasOpen: startWasOpen,
                ways: put.ways.map(\.ends)
            )
        )
    }

    /// Takes every held line off the route, newest first, and answers the ones
    /// still as they were left, oldest first. One the hiker has changed stays,
    /// with its legs asked like any others, and so does every line under it.
    private func liftHeldLines() -> [TrailHeldLine] {
        let lines = heldLines
        heldLines = []
        var lifted: [TrailHeldLine] = []
        for line in lines.reversed() {
            if let stood = removeTraced(line) {
                lifted.append(stood)
            } else {
                for ends in line.ways { abandonRouting(of: ends) }
            }
        }
        return lifted.reversed()
    }

    /// `line` as it stands on the route now, or `nil` if it can no longer be
    /// taken off: its points must be where it put them, at the end of the route
    /// or in front of its one point, and its legs must still be there.
    func standing(_ line: TrailHeldLine) -> TrailHeldLine? {
        let count = line.points.count
        let run = Array(line.isAtStart ? waypoints.prefix(count) : waypoints.suffix(count))
        let isAsLeft = run.elementsEqual(line.points) { $0.id == $1.id && $0.routeCoordinate == $1.routeCoordinate }
        let isInItsPlace = !line.isAtStart || waypoints.count == count + 1
        guard isAsLeft, isInItsPlace, hasLegs(of: line) else { return nil }
        return line.with(points: run)
    }

    /// Whether every leg `line` drew is still one of the legs it stands on:
    /// those of its own points and, after the route's last, the way back.
    ///
    /// Only those, because a loop begun at another stop can have the line's
    /// way back as an ordinary leg.
    private func hasLegs(of line: TrailHeldLine) -> Bool {
        let legsBefore = line.isAtStart ? 0 : max(0, waypoints.count - line.points.count - 1)
        let stoodOn = legs.dropFirst(legsBefore)
        return line.ways.allSatisfy { way in stoodOn.contains { $0.ends == way } }
    }

    /// The leg the router is asked about next: the first in the drawing that
    /// waits for it.
    var nextAwaitedLeg: TrailLegEnds? {
        legs.first(where: isAwaitingRoute)?.ends
    }

    /// Whether a leg between these ends is waiting for the router.
    func isAwaitingRoute(_ ends: TrailLegEnds) -> Bool {
        legs.contains { $0.ends == ends && isAwaitingRoute($0) }
    }

    /// Whether `leg` is waiting for the router. One drawn with a finger waits
    /// for its paths instead, and an answer asked for before it was drawn is
    /// not about it.
    private func isAwaitingRoute(_ leg: TrailLeg) -> Bool {
        leg.snap.isRouting && !heldLines.contains { $0.ownsItsLegs && $0.ways.contains(leg.ends) }
    }

    /// Hands the legs of every held line to the router: they are about to stop
    /// being the finger's.
    func releaseHeldLegs() {
        for index in heldLines.indices { heldLines[index].ownsItsLegs = false }
    }

    /// What a route put down, for the line that may have to take it up again.
    private struct Placed {
        var points: [TrailWaypoint]
        var goesFirst: Bool
        var ways: [TrailLegChoice]
    }

    /// Puts what a drawn line came to on the route. Answers `nil`, and changes
    /// nothing, for a line that came to nothing.
    ///
    /// - Parameter old: the line this one stands in place of.
    @discardableResult private func place(
        _ route: TrailTraceRoute,
        waiting: Bool,
        inPlaceOf old: TrailHeldLine?
    ) -> Placed? {
        guard !route.stops.isEmpty || route.returnsToStart else { return nil }
        let lone = waypoints.count == 1 ? waypoints[0].routeCoordinate : nil
        // Brought to the route's one point: it ends there, on that pin.
        let arrivesAtLone = lone != nil && route.stops.count > 1 && route.stops.last?.coordinate == lone
        let goesFirst = startIsOpen || arrivesAtLone
        var previous = goesFirst ? nil : waypoints.last?.routeCoordinate
        var points: [TrailWaypoint] = []
        var ways: [TrailLegChoice] = []
        for (index, stop) in route.stops.indexed() {
            if let way = Self.choice(stop.way, from: previous, to: stop.coordinate, stop.hasUncheckedAccess) {
                ways.append(way)
            }
            previous = stop.coordinate
            guard !(arrivesAtLone && index == route.stops.count - 1) else { continue }
            points.append(TrailWaypoint(coordinate: stop.coordinate.clCoordinate, name: stop.name))
        }
        if route.returnsToStart {
            let start = (goesFirst ? points.first : waypoints.first ?? points.first)?.routeCoordinate
            if let back = Self.choice(route.wayBack, from: previous, to: start, route.wayBackHasUncheckedAccess) {
                ways.append(back)
            }
        }
        if let old { points = Self.standing(points, inPlaceOf: old) }
        addTraced(
            points,
            atStart: goesFirst,
            ways: ways,
            returningToStart: route.returnsToStart,
            waiting: waiting
        )
        return Placed(points: points, goesFirst: goesFirst, ways: ways)
    }

    /// `points` with the stops at a line's two ends still the stops that stood
    /// there while it was held.
    ///
    /// An end moves a few metres as it goes onto a path, but is the same stop
    /// to the hiker, who may have its card open, so it keeps its identity. Its
    /// name and height stay only if it did not move, as for a stop that is
    /// dragged.
    private static func standing(_ points: [TrailWaypoint], inPlaceOf old: TrailHeldLine) -> [TrailWaypoint] {
        var points = points
        let stroke = old.stroke
        let ends = [
            (stroke.coordinates.first, points.indices.first),
            (stroke.coordinates.last, points.indices.last),
        ]
        for case let (end?, index?) in ends {
            let point = points[index]
            let offEnd = RouteGeometry.distanceMeters(from: point.clCoordinate, to: end.clCoordinate)
            guard offEnd <= stroke.reachMeters,
                  let stood = old.points.first(where: { $0.routeCoordinate == end }) else { continue }
            let isWhereItStood = point.routeCoordinate == stood.routeCoordinate
            points[index] = TrailWaypoint(
                coordinate: point.clCoordinate,
                id: stood.id,
                name: isWhereItStood ? stood.name : point.name,
                heightMeters: isWhereItStood ? stood.heightMeters : nil
            )
        }
        return points
    }

    /// `way` as the way chosen between two points, if it still runs from the
    /// one to the other.
    private static func choice(
        _ way: [RouteCoordinate],
        from start: RouteCoordinate?,
        to end: RouteCoordinate?,
        _ hasUncheckedAccess: Bool
    ) -> TrailLegChoice? {
        guard let start, let end, way.count > 1, way.first == start, way.last == end else { return nil }
        return TrailLegChoice(
            start: start,
            end: end,
            coordinates: way,
            distanceMeters: RouteGeometry.lengthMeters(of: way.map(\.clCoordinate)),
            travelTime: nil,
            hasUncheckedAccess: hasUncheckedAccess
        )
    }
}

/// A line that stands on the route as it was drawn, and what it put there, so
/// that it can be taken up again when its paths are found.
nonisolated struct TrailHeldLine: Identifiable, Sendable {
    /// Kept when the line is laid down again: its answer comes to this.
    let id: UUID
    let stroke: TrailStroke
    /// What its paths were found to be, while the route cannot take it
    /// (``TrailDraftController/receive(_:forLine:)``).
    var found: TrailTrace?
    /// The points it put on the route, in order.
    private(set) var points: [TrailWaypoint]
    /// Whether they went in front of the route's one point and not after its
    /// last.
    let isAtStart: Bool
    /// Whether it closed the route into a loop.
    let closedLoop: Bool
    /// Whether the route's one point had its start open before the line.
    let startWasOpen: Bool
    /// The legs drawn along the finger's own line.
    let ways: [TrailLegEnds]
    /// Whether those legs are still the finger's, so that no router's answer
    /// about the same ends is drawn over them. Not once they were straightened
    /// or given back to the router.
    var ownsItsLegs = true

    /// The line with its points as they stand on the route now.
    func with(points: [TrailWaypoint]) -> Self {
        var line = self
        line.points = points
        return line
    }
}
