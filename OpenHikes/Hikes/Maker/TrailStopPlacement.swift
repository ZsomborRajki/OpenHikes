//
//  TrailStopPlacement.swift
//  OpenHikes
//
//  Where *Add Stop* puts a spot, worked out before the button is pressed.
//
//  The maker has one verb for a spot on the map, and for a year it had one
//  answer to where the stop went: into the leg nearest to it, never onto the
//  end. That was chosen so a press meant as "on the way" would not become a
//  new destination, and on a loop it was wrong both ways. Past the end of
//  three quarters of a circle the nearest leg is the first one — the new
//  point became the first stop and the route doubled back to reach it — or
//  the last one, where it landed before the destination it was meant to
//  follow.
//
//  ## On the line goes in, anywhere else goes on
//
//  A spot **on the drawn line** goes into the leg it is on, as before. A spot
//  anywhere else becomes the new end of the route, which is where Apple Maps'
//  own Add Stop puts one and what this screen's list row has always done.
//  A stop that belongs somewhere else is moved by dragging its row.
//
//  *On the line* is asked two ways, because a spot is pointed at two ways. A
//  press is judged on the glass, by the leg under the thumb, which the map
//  hands over as `preferredLeg`. A place or a photograph has no thumb on it,
//  so it is judged on the ground: within ``TrailDraft/onLineMeters`` of a leg.
//
//  ## Said before it is done
//
//  The card says where the stop will go under its heading, and the map draws
//  the leg it would add as a dashed line — ``TrailDraft/placementHint(for:)``
//  and ``TrailDraft/previewCoordinates(for:ofStopAt:)``. Both are read off the
//  same ``TrailStopPlacement`` the button then acts on, so what is promised is
//  what happens.
//
//  ## A loop closes at its start
//
//  A spot beside the first point of a route that has not come back yet is
//  where a loop closes — ``TrailDraft/closesLoop(at:)``, by the distance
//  ``RouteShape`` already calls a loop. The card offers that first and *Add
//  Stop* beside it, since a stop near the start is still a thing a hiker can
//  mean.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

/// Where a new stop joins the route.
nonisolated enum TrailStopPlacement: Equatable, Sendable {
    /// After the last point: the new end of the route. In a loop, the last
    /// stop before the way back.
    case end
    /// Into an open start or destination field.
    case field(TrailStopRole)
    /// Into the leg at this index, between the two points it joins.
    case leg(Int)
}

extension TrailDraft {
    /// How near a leg a place has to stand to be *on* it: the distance at
    /// which the trail is said to touch a place at all — see
    /// ``TrailPlaceAnchor/touchedOffRouteMeters``.
    static let onLineMeters = TrailPlaceAnchor.touchedOffRouteMeters

    /// Where a stop at `coordinate` would go — see the file header.
    ///
    /// - Parameters:
    ///   - preferredLeg: the leg a press landed on. Ignored when out of range.
    ///   - reach: how far from a leg, on the ground, still counts as on it.
    ///     `nil` for a press, which was judged on the glass instead.
    func placement(
        ofStopAt coordinate: CLLocationCoordinate2D,
        preferringLeg preferredLeg: Int? = nil,
        onLineWithin reach: Double? = nil
    ) -> TrailStopPlacement {
        if case .open(let role) = slots.first(where: { $0.waypointIndex == nil }) { return .field(role) }
        if let preferredLeg, legs.indices.contains(preferredLeg) { return .leg(preferredLeg) }
        if let reach, let nearest = nearestLeg(to: coordinate), nearest.offRouteMeters <= reach {
            return .leg(nearest.index)
        }
        return .end
    }

    /// Puts a stop where ``placement(ofStopAt:preferringLeg:onLineWithin:)``
    /// says it goes. What the place card's *Add Stop* does.
    func addStop(
        _ coordinate: CLLocationCoordinate2D,
        named name: String = "",
        preferringLeg preferredLeg: Int? = nil,
        onLineWithin reach: Double? = nil
    ) {
        switch placement(ofStopAt: coordinate, preferringLeg: preferredLeg, onLineWithin: reach) {
        case .field(let role): fill(role, with: coordinate, named: name)
        case .leg(let index): insert(coordinate, intoLegAt: index, named: name)
        case .end: append(coordinate, named: name)
        }
    }

    /// Whether the route could go back to its start and does not yet.
    var offersReturnToStart: Bool {
        !returnsToStart && waypoints.count >= Self.fewestPointsInALoop
    }

    /// Whether a spot is where an open route would close into a loop: beside
    /// its first point, by the distance two ends of a loop may leave.
    func closesLoop(at coordinate: CLLocationCoordinate2D) -> Bool {
        guard offersReturnToStart, let start = waypoints.first else { return false }
        return RouteGeometry.distanceMeters(from: start.clCoordinate, to: coordinate)
            <= RouteShape.closingToleranceMeters
    }

    /// What the card says about where the stop will go, or `nil` for an open
    /// field, whose row already says it.
    ///
    /// By the pins' numbers, which are what a hiker is looking at.
    func placementHint(for placement: TrailStopPlacement) -> String? {
        switch placement {
        case .field:
            return nil
        case .end:
            return returnsToStart
                ? String(localized: "Last stop before the way back")
                : String(localized: "New end of the route")
        case .leg(let index):
            guard !waypoints.isEmpty else { return nil }
            let before = index + 1
            let after = (index + 1) % waypoints.count + 1
            return String(localized: "Between \(before) and \(after)")
        }
    }

    /// The line a stop would add, drawn before it is added: from the point it
    /// would follow, through the spot, to the point it would come before.
    /// Empty where there is nothing to join it to.
    func previewCoordinates(
        for placement: TrailStopPlacement,
        ofStopAt coordinate: CLLocationCoordinate2D
    ) -> [CLLocationCoordinate2D] {
        switch placement {
        case .field(let role):
            guard let other = waypoints.first?.clCoordinate else { return [] }
            return role == .start ? [coordinate, other] : [other, coordinate]
        case .leg(let index):
            guard legs.indices.contains(index) else { return [] }
            return [legs[index].ends.startCoordinate, coordinate, legs[index].ends.endCoordinate]
        case .end:
            guard let last = waypoints.last?.clCoordinate else { return [] }
            let back = returnsToStart ? waypoints.first.map { [$0.clCoordinate] } ?? [] : []
            return [last, coordinate] + back
        }
    }

    /// The way back a closed loop would add: from the last point to the
    /// first. Empty for a route that cannot close.
    var returnPreviewCoordinates: [CLLocationCoordinate2D] {
        guard offersReturnToStart, let last = waypoints.last, let first = waypoints.first else { return [] }
        return [last.clCoordinate, first.clCoordinate]
    }

    /// Which leg of the line runs nearest to `coordinate` and how far from it
    /// that is, or `nil` when there is no line.
    ///
    /// Measured on the ground rather than on the glass, unlike the leg
    /// hit-test that answers a thumb: this is a question about where a place
    /// belongs in a route, and the answer must not depend on how the camera
    /// happened to be turned.
    ///
    /// Distance to the leg's drawn shape rather than to the straight line
    /// between its ends, so a snapped leg that loops round a spur is judged by
    /// the path it actually follows.
    func nearestLeg(to coordinate: CLLocationCoordinate2D) -> (index: Int, offRouteMeters: Double)? {
        var best: (index: Int, offRouteMeters: Double)?
        for (index, leg) in legs.enumerated() {
            let shape = leg.coordinates.count > 1
                ? leg.coordinates
                : leg.ends.straightCoordinates
            for (start, end) in shape.adjacentPairs() {
                let projection = RouteGeometry.project(
                    coordinate,
                    onSegmentFrom: CLLocationCoordinate2D(
                        latitude: start.latitude,
                        longitude: start.longitude
                    ),
                    to: CLLocationCoordinate2D(
                        latitude: end.latitude,
                        longitude: end.longitude
                    )
                )
                guard projection.offRouteMeters < best?.offRouteMeters ?? .infinity else { continue }
                best = (index, projection.offRouteMeters)
            }
        }
        return best
    }
}
