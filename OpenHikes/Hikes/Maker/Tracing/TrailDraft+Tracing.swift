//
//  TrailDraft+Tracing.swift
//  OpenHikes
//
//  Where a drawn line joins the route, and its stops put on it.
//
//  A line is drawn onto a route that may already have points, and the
//  owner's rule for a stop holds for a line too: **onto the end of the
//  route** (`TrailStopPlacement.swift`). So a line's points follow the
//  route's last, and where a route returns to its start they go in before
//  the way back, as every later point does (``TrailDraft/returnsToStart``).
//
//  ## A line drawn from the route, or to it, joins it
//
//  A finger put down on the route's last pin means *go on from here*, not *a
//  second stop beside this one*. So a stroke that begins within its own
//  reach of the route's last point runs from that point, and one that ends
//  within reach of the route's first closes the loop. A route of one point
//  is the one case with two readings: the line drawn *to* the pin ends on
//  it, and the pin becomes the destination, since a line that arrives
//  somewhere was drawn to get there.
//
//  On a route that already returns to its start, a stroke from its last
//  point round to its first is the way back itself, so it takes the place of
//  the one there and adds no stop. One brought to the start from anywhere
//  else ends on a stop of its own, before the way back.
//
//  ## A line is on the route from the moment the finger lifts
//
//  Finding a line's paths reads a trail graph, which can take seconds, and
//  the maker's rule is that nothing waits (`TrailLeg.swift`): Save, Back and
//  a launch that never comes all keep the route as it stands. So a line is
//  put on the route at once, **as it was drawn** (``TrailDraft/hold(_:)``):
//  its two ends as stops, and the finger's own line between them as a leg
//  that waits, drawn dashed like one being routed. What Save writes while
//  the paths are still being found is that line.
//
//  When the paths are found, the line as it was drawn comes off and what it
//  came to goes on in its place (``TrailDraft/settle(_:as:)``), **joined to
//  the route as the route is by then**. The hiker may have moved the start,
//  changed the mode or drawn again meanwhile, so nothing about where the
//  line meets the route is carried across the wait: the ends are read, the
//  stops worked out and both put down in one turn.
//
//  Every line still waiting comes off for that turn, newest first, and goes
//  back on after it, oldest first, since each was drawn onto the one before
//  and that one has just moved onto its paths.
//
//  ## A line the hiker has changed is the hiker's
//
//  A held line's stops are stops: they can be dragged, removed and built
//  on. One whose stops are no longer where it left them, at the end of the
//  route or in front of its one point, is not replaced when its paths are
//  found. Its stops stay as the hiker made them and its legs are asked of
//  the router like any others (``TrailHeldLine``). So is a way back drawn
//  over a loop's own, once the loop is opened or ends at another stop.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

extension TrailDraft {
    /// How long a stroke has to be, in reaches, to end where it began and be
    /// a loop rather than a slip of the finger.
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
            // Round from the one point and back to it is a loop. Otherwise
            // the line goes on from it, or arrives at it.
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

    /// Puts a line on the route as it was drawn, to stand there until its
    /// paths are found — see the file header.
    func hold(_ stroke: TrailStroke) {
        hold(stroke, inPlaceOf: nil)
    }

    /// Puts what `stroke` came to on the route in place of the line as it
    /// was drawn — see the file header. Changes nothing for a line that is
    /// no longer held, or that the hiker has changed.
    func settle(_ stroke: TrailStroke, as trace: TrailTrace) {
        // The oldest line that is this one: two alike are read in the order
        // they were drawn.
        var isSettled = false
        relayHeldLines { line in
            guard !isSettled, line.stroke == stroke else { return nil }
            isSettled = true
            return trace
        }
    }

    /// Gives up on the paths of every line still held, and keeps each as the
    /// stops it passes: what a line is where no graph can be read, and what
    /// the maker closing leaves of one, so the drawing reopens on its shape.
    func settleHeldLinesAsDrawn() {
        relayHeldLines { .loose($0.stroke) }
    }

    /// Takes every held line up and puts each down again, oldest first: as
    /// what `found` says it came to, or held as it was where that is `nil`.
    private func relayHeldLines(_ found: (TrailHeldLine) -> TrailTrace?) {
        // A loop the hiker closed is theirs, and outlives the moment its
        // points are too few for one. Closed again after each line, so the
        // next meets the loop it was drawn onto.
        let hasOwnLoop = returnsToStart && !heldLines.contains(where: \.closedLoop)
        for line in liftHeldLines() {
            if let trace = found(line) {
                let ends = traceEnds(for: line.stroke)
                let route = trace.route(between: ends)
                // A line that was drawn is never taken off the route for
                // having come to nothing.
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
                stroke: stroke,
                points: put.points,
                isAtStart: put.goesFirst,
                closedLoop: returnsToStart && !wasReturning,
                redrewWayBack: route.returnsToStart && wasReturning,
                startWasOpen: startWasOpen,
                ways: put.ways.map(\.ends)
            )
        )
    }

    /// Takes every held line off the route, newest first, and answers the
    /// ones that were still as they were left, oldest first. One the hiker
    /// has changed stays on the route, with its legs asked like any others,
    /// and so does every line under it.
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
    /// taken off it — see ``removeTraced(_:)``.
    func standing(_ line: TrailHeldLine) -> TrailHeldLine? {
        let count = line.points.count
        let run = Array(line.isAtStart ? waypoints.prefix(count) : waypoints.suffix(count))
        let isAsLeft = run.elementsEqual(line.points) { $0.id == $1.id && $0.routeCoordinate == $1.routeCoordinate }
        guard isAsLeft, returnsToStart || !(line.closedLoop || line.redrewWayBack) else { return nil }
        if line.redrewWayBack, !line.begins(at: waypoints.dropLast(count).last) { return nil }
        return line.with(points: run)
    }

    /// Whether a leg between these ends is waiting for the router. One drawn
    /// with a finger waits for its paths instead, and an answer asked for
    /// before it was drawn is not about it — see ``TrailHeldLine``.
    func isAwaitingRoute(_ ends: TrailLegEnds) -> Bool {
        legs.contains { $0.ends == ends && $0.snap.isRouting }
            && !heldLines.contains { $0.ownsItsLegs && $0.ways.contains(ends) }
    }

    /// Hands the legs of every held line to the router: they are about to
    /// stop being the finger's.
    func releaseHeldLegs() {
        for index in heldLines.indices { heldLines[index].ownsItsLegs = false }
    }

    /// Puts what a drawn line came to on the route. Changes nothing for a
    /// line that came to nothing.
    func addTrace(_ route: TrailTraceRoute) {
        place(route, waiting: false, inPlaceOf: nil)
    }

    /// What a route put down, for the line that may have to take it up
    /// again.
    private struct Placed {
        var points: [TrailWaypoint]
        var goesFirst: Bool
        var ways: [TrailLegChoice]
    }

    /// Puts what a drawn line came to on the route. Changes nothing, and
    /// answers nothing, for a line that came to nothing.
    ///
    /// - Parameter old: the line this one stands in place of, whose end
    ///   stops the new ones are — see ``standing(_:inPlaceOf:)``.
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

    /// `points` with the stops at a line's two ends still the stops that
    /// stood there while it was held.
    ///
    /// A line's end moves a few metres as it goes onto a path, and is the
    /// same stop to the hiker: the pin they may have opened a card on. So it
    /// keeps its identity, and the map moves its pin rather than taking one
    /// off and putting another on. What was looked up about the spot, its
    /// name and height, stays only with a stop that did not move, as it does
    /// for a stop that is dragged (``TrailDraft/move(waypointAt:to:)``).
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

/// A line drawn with a finger that stands on the route as it was drawn,
/// and what it put there, so that it can be taken up again when its paths
/// are found — see the file header.
nonisolated struct TrailHeldLine: Equatable, Sendable {
    let stroke: TrailStroke
    /// The points it put on the route, in order.
    private(set) var points: [TrailWaypoint]
    /// Whether they went in front of the route's one point rather than
    /// after its last.
    let isAtStart: Bool
    /// Whether it closed the route into a loop.
    let closedLoop: Bool
    /// Whether it is the way back of a loop that was closed before it, whose
    /// own way back it stands over.
    let redrewWayBack: Bool
    /// Whether the route's one point had its start open before the line.
    let startWasOpen: Bool
    /// The legs drawn along the finger's own line, which wait for its
    /// paths and are let go if it is never taken up.
    let ways: [TrailLegEnds]
    /// Whether those legs are still the finger's, so that no router's answer
    /// about the same ends is drawn over them. Not once they were
    /// straightened or given back to the router.
    var ownsItsLegs = true

    /// The line with its points as they stand on the route now.
    func with(points: [TrailWaypoint]) -> Self {
        var line = self
        line.points = points
        return line
    }

    /// Whether the line was begun within its reach of `point`.
    func begins(at point: TrailWaypoint?) -> Bool {
        guard let point, let first = stroke.coordinates.first else { return false }
        return RouteGeometry.distanceMeters(from: first.clCoordinate, to: point.clCoordinate) <= stroke.reachMeters
    }
}
