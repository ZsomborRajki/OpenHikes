//
//  TrailPointRanking.swift
//  OpenHikes
//
//  Which of the places a search answered with are offered, and in what order:
//  the nearest to the line being drawn, or to the middle of the map where there
//  is no line yet.
//
//  It runs over everything the box held against a snapped line of thousands of
//  points. That is over a million projections, so
//  ``TrailPointRanking/offered(from:along:in:excluding:limit:)`` is
//  `@concurrent`.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

/// What a place search hands over.
nonisolated struct TrailPointAnswer: Equatable, Sendable {
    /// The places on offer.
    var places: [TrailPlace]
    /// What the area holds that is already marked. A screen that keeps what it
    /// was handed offers one of these again once it is removed.
    var held: [TrailPlace] = []
    /// Whether the area holds more than fit in `places`, so that a kind missing
    /// from them may still be mapped there.
    var isCut = false
    /// Why the area was not answered for. The places are then only those this
    /// device knew of.
    var outage: CuratedTrailOutage?
}

nonisolated enum TrailPointRanking {
    /// The whole choosing step: the places already marked taken out
    /// (``TrailPlaceHolding``), and then the nearest `limit` of what is left.
    /// In that order, or the hiker's own hut would take one of the places on
    /// offer and then be removed.
    ///
    /// - Parameter area: Where the map is looking, for a drawing with no line
    ///   yet. Not its center, because a `CLLocationCoordinate2D` is not
    ///   `Sendable`.
    @concurrent
    static func offered(
        from found: [TrailPlace],
        along route: [RouteCoordinate],
        in area: CommunitySearchArea?,
        excluding placed: [TrailPlace],
        limit: Int = TrailPointQuery.maximumResults
    ) async -> TrailPointAnswer {
        let unheld = TrailPlaceHolding.unheld(found, by: placed)
        let free = Set(unheld.map(\.id))
        let places = chosen(from: unheld, along: route, around: area?.coordinate, limit: limit)
        return TrailPointAnswer(
            places: places,
            held: found.filter { !free.contains($0.id) },
            isCut: places.count < unheld.count
        )
    }

    /// `found` without the places within ``TrailPlace/alreadyMarkedMeters`` of
    /// one of `placed`.
    static func excluding(
        _ placed: [TrailPlace],
        from found: [TrailPlace]
    ) -> [TrailPlace] {
        guard !placed.isEmpty else { return found }
        return found.filter { candidate in
            !placed.contains { marked in
                RouteGeometry.distanceMeters(
                    from: marked.clCoordinate,
                    to: candidate.clCoordinate
                ) <= TrailPlace.alreadyMarkedMeters
            }
        }
    }

    /// The `limit` places of `found` nearest the line, or nearest `center`
    /// where there is no line. With neither, which nothing in the app is, the
    /// first `limit`.
    static func chosen(
        from found: [TrailPlace],
        along route: [RouteCoordinate],
        around center: CLLocationCoordinate2D?,
        limit: Int = TrailPointQuery.maximumResults
    ) -> [TrailPlace] {
        guard found.count > limit else { return found }
        let anchors = TrailPlaceOrder.anchors(of: found, along: route)
        if anchors.isEmpty {
            guard let center else { return Array(found.prefix(limit)) }
            return nearest(found, to: center, limit: limit)
        }
        return found
            .map { place in
                // Not reached while `anchors` holds every place: spelled out
                // because the two are joined by a dictionary lookup.
                (place: place, distance: anchors[place.id]?.offRouteMeters ?? .infinity)
            }
            .min(count: limit) { $0.distance < $1.distance }
            .map(\.place)
    }

    /// The `limit` places nearest one coordinate, nearest first. The one order
    /// of every answer with no line: a search before anything is drawn, the
    /// places kept on the device and those of a kept square.
    static func nearest(
        _ places: [TrailPlace],
        to center: CLLocationCoordinate2D,
        limit: Int
    ) -> [TrailPlace] {
        places
            .map { place in
                (place: place, distance: RouteGeometry.distanceMeters(from: center, to: place.clCoordinate))
            }
            // Measured once per place, because a comparator would measure both
            // sides of every comparison.
            .min(count: limit) { $0.distance < $1.distance }
            .map(\.place)
    }
}
