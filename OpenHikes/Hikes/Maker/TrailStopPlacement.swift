//
//  TrailStopPlacement.swift
//  OpenHikes
//
//  Where *Add Stop* puts a spot, worked out before the button is pressed.
//
//  **On the line goes in, anywhere else goes onto the end**, by the owner's
//  decision. Into the nearest leg every time could not draw a loop: past
//  three quarters of a circle the nearest leg is the first one.
//
//  *On the line* is asked two ways. A press is judged on screen, by the leg
//  under the thumb, which the map hands over as `preferredLeg`. A place or a
//  photograph is judged on the ground, within ``TrailDraft/onLineMeters`` of
//  a leg.
//
//  **Said before it is done.** The card's hint
//  (``TrailDraft/placementHint(for:)``) and the dashed line on the map
//  (``TrailDraft/previewCoordinates(for:ofStopAt:)``) are read off the
//  ``TrailStopPlacement`` the button then acts on, so what is promised is
//  what happens.
//
//  A spot beside the first point of an open route is where a loop closes
//  (``TrailDraft/closesLoop(at:)``). The card offers that first and *Add
//  Stop* beside it.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

/// Where a new stop joins the route.
nonisolated enum TrailStopPlacement: Equatable, Sendable {
    /// After the last point: the new end of the route, or in a loop the last
    /// stop before the way back.
    case end
    /// Into an open start or destination field.
    case field(TrailStopRole)
    /// Into the leg at this index, between the two points it joins.
    case leg(Int)
}

extension TrailDraft {
    /// How near a leg a place has to stand to be *on* it: the distance at which
    /// the trail is said to touch a place at all.
    static let onLineMeters = TrailPlaceAnchor.touchedOffRouteMeters

    /// Where a stop at `coordinate` would go. See the file header.
    ///
    /// - Parameter preferredLeg: the leg a press landed on. Ignored when out of
    ///   range.
    /// - Parameter reach: how far from a leg, on the ground, still counts as on
    ///   it. `nil` for a press.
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
    /// says it goes.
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
    /// its first point, by the distance ``RouteShape`` calls a loop.
    func closesLoop(at coordinate: CLLocationCoordinate2D) -> Bool {
        guard offersReturnToStart, let start = waypoints.first else { return false }
        return RouteGeometry.distanceMeters(from: start.clCoordinate, to: coordinate)
            <= RouteShape.closingToleranceMeters
    }

    /// What the card says about where the stop will go, by the pins' numbers,
    /// or `nil` for an open field, whose row already says it.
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

    /// The line a stop would add: from the point it would follow, through the
    /// spot, to the point it would come before. Empty where there is nothing to
    /// join it to.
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

    /// The way back a closed loop would add, or empty for a route that cannot
    /// close.
    var returnPreviewCoordinates: [CLLocationCoordinate2D] {
        guard offersReturnToStart, let last = waypoints.last, let first = waypoints.first else { return [] }
        return [last.clCoordinate, first.clCoordinate]
    }

    /// Which leg of the line runs nearest to `coordinate` and how far from it
    /// that is, or `nil` when there is no line.
    ///
    /// On the ground and not on screen, because where a place belongs in a
    /// route must not depend on the camera. To the leg's drawn shape, so that a
    /// leg that loops round a spur is judged by its path.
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
