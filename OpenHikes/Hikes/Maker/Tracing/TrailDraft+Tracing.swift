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
//  The ends are read when the stroke's turn comes and its stops are put down
//  when its route lands, and the route may have been edited between. Nothing
//  here trusts that it was not: a way is kept only where it still runs
//  between the two points it was drawn between, and the rest is asked of the
//  router like any leg.
//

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
        if !returnsToStart, meets(last, routeStart) { ends.loopStart = routeStart }
        return ends
    }

    /// Puts what a drawn line came to on the route. Changes nothing for a
    /// line that came to nothing.
    func addTrace(_ route: TrailTraceRoute) {
        guard !route.stops.isEmpty || route.returnsToStart else { return }
        let lone = waypoints.count == 1 ? waypoints[0].routeCoordinate : nil
        // Brought to the route's one point: it ends there, on that pin.
        let arrivesAtLone = lone != nil && route.stops.count > 1 && route.stops.last?.coordinate == lone
        let goesFirst = startIsOpen || arrivesAtLone
        var previous = goesFirst ? nil : waypoints.last?.routeCoordinate
        var points: [TrailWaypoint] = []
        var ways: [TrailLegChoice] = []
        for (index, stop) in route.stops.enumerated() {
            if let way = Self.choice(stop.way, from: previous, to: stop.coordinate) { ways.append(way) }
            previous = stop.coordinate
            guard !(arrivesAtLone && index == route.stops.count - 1) else { continue }
            points.append(TrailWaypoint(coordinate: stop.coordinate.clCoordinate, name: stop.name))
        }
        if route.returnsToStart {
            let start = goesFirst ? points.first?.routeCoordinate : waypoints.first?.routeCoordinate
            if let back = Self.choice(route.wayBack, from: previous, to: start ?? points.first?.routeCoordinate) {
                ways.append(back)
            }
        }
        addTraced(points, atStart: goesFirst, ways: ways, returningToStart: route.returnsToStart)
    }

    /// `way` as the way chosen between two points, if it still runs from the
    /// one to the other — see the file header.
    private static func choice(
        _ way: [RouteCoordinate],
        from start: RouteCoordinate?,
        to end: RouteCoordinate?
    ) -> TrailLegChoice? {
        guard let start, let end, way.count > 1, way.first == start, way.last == end else { return nil }
        return TrailLegChoice(
            start: start,
            end: end,
            coordinates: way,
            distanceMeters: RouteGeometry.lengthMeters(of: way.map(\.clCoordinate)),
            travelTime: nil
        )
    }
}
