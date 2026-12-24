//
//  TrailPlaceCorridorSearch.swift
//  OpenHikes
//
//  Finding the OpenStreetMap places on and around a finished trail: see
//  ``HikePlacesAroundView``. At its narrowest it keeps what the maker's save
//  does (``TrailPlaceAnchor/touchedOffRouteMeters``).
//
//  - **The line is asked about in circles of at most
//    ``TrailPlaceCorridorSearch/stretchRadiusMeters``.** A recorded day is
//    longer than one query may be wide, and one box around a long loop would be
//    mostly ground the line never enters.
//  - **One circle at a time**, because simultaneous requests from one phone
//    earn Overpass's `429`. A circle that is refused is answered from the
//    device, and the refusal is reported beside whatever was found.
//  - **A pause is not trail** (*The app* in AGENTS.md), so nothing is filled in
//    across one and no stretch begins at the point before it. A long transfer
//    would spend every circle before the resumed walk is reached.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated enum TrailPlaceCorridorSearch {
    /// The widest stretch of line asked about at once, in meters of radius.
    static let stretchRadiusMeters: Double = 5000

    /// How far past the line a stretch's circle reaches, for a hut that
    /// Overpass answers as the center of its building.
    static let marginMeters: Double = 150

    /// The most stretches one search makes. Past that they grow, up to the
    /// query's own ceiling, and a line longer than twelve of those (235 km if
    /// it were straight) is searched only as far as the twelfth. Picked by
    /// reasoning, not measured.
    static let maximumAreas = 12

    struct Outcome: Equatable, Sendable {
        /// The places within reach of the line, in walking order. Measured
        /// here, off the main actor, so the sheet need not.
        var rows: [TrailPlaceRow]
        /// The first refusal, if any stretch was refused. ``rows`` has what was
        /// found elsewhere.
        var outage: CuratedTrailOutage?
    }

    /// The circles a search asks about, in order along the line.
    ///
    /// A stretch grows point by point until its circle would pass the radius,
    /// and the next begins at the last point that fit, so no piece of line is
    /// left between them. The walk after a pause joins the stretch before it
    /// only if it fits there, and otherwise begins one at the point it resumed
    /// on.
    ///
    /// `reach` is how far off the line a place may stand, and widens every
    /// circle: see ``marginMeters(reaching:)``.
    static func areas(
        along route: [RouteCoordinate],
        reaching reach: Double = TrailPlaceAnchor.touchedOffRouteMeters
    ) -> [CommunitySearchArea] {
        areas(
            along: route,
            stretchRadius: stretchRadiusMeters - marginMeters,
            margin: marginMeters(reaching: reach),
            maximumAreas: maximumAreas,
            ceiling: TrailPointQuery.maximumRadiusMeters
        )
    }

    /// The same cut at sizes the caller chooses, for the Wikimedia Commons
    /// photographs along a route: see
    /// ``CommonsTrailPhotos/stretchRadiusMeters``.
    ///
    /// - Parameters:
    ///   - stretchRadius: How much of the line one circle covers, in meters of
    ///     radius before `margin` is added.
    ///   - margin: How far past the line every circle reaches.
    ///   - maximumAreas: The most circles before they grow and no longer
    ///     multiply.
    ///   - ceiling: The widest circle the service asked will answer.
    static func areas(
        along route: [RouteCoordinate],
        stretchRadius: Double,
        margin: Double,
        maximumAreas: Int,
        ceiling: Double
    ) -> [CommunitySearchArea] {
        guard route.count > 1 else { return [] }
        var radius = stretchRadius + margin
        while true {
            let cut = areas(along: route, radius: radius, margin: margin)
            if cut.count <= maximumAreas || radius >= ceiling {
                return Array(cut.prefix(maximumAreas))
            }
            radius = min(radius * 2, ceiling)
        }
    }

    /// How far past the line a circle reaches for places up to `reach` off it:
    /// ``marginMeters`` more, for the hut answered as the center of its
    /// building.
    static func marginMeters(reaching reach: Double) -> Double {
        max(reach, TrailPlaceAnchor.touchedOffRouteMeters) - TrailPlaceAnchor.touchedOffRouteMeters + marginMeters
    }

    private static func areas(
        along route: [RouteCoordinate],
        radius: Double,
        margin: Double
    ) -> [CommunitySearchArea] {
        var result: [CommunitySearchArea] = []
        var box: Box?
        for run in route.trailRuns.walkedRuns {
            for (offset, point) in densified(route[run], step: radius - margin).enumerated() {
                guard let current = box else {
                    box = Box(point)
                    continue
                }
                var grown = current
                grown.include(point)
                if grown.radiusMeters + margin <= radius {
                    box = grown
                } else {
                    result.append(current.area(margin: margin))
                    // Along a walk the next stretch starts where this one
                    // stopped. Across a pause it starts where the walk resumed.
                    var next = Box(offset == 0 ? point : current.last)
                    next.include(point)
                    box = next
                }
            }
        }
        if let box {
            result.append(box.area(margin: margin))
        }
        return result
    }

    /// One walked run with points added along any segment longer than `step`.
    ///
    /// A stretch that starts afresh holds two points whatever their distance.
    /// One long segment of a sparse file would make a circle wider than
    /// ``TrailPointQuery/maximumRadiusMeters``, which the query answers with
    /// nothing, and the stretch would be skipped without a word.
    /// ``RouteGeometry/interpolate(from:to:fraction:)`` goes the short way
    /// round, or a segment across ±180° would be filled in across the whole
    /// world.
    private static func densified(_ run: ArraySlice<RouteCoordinate>, step: Double) -> [RouteCoordinate] {
        guard step > 0, let first = run.first else { return Array(run) }
        var result: [RouteCoordinate] = [first]
        for (from, to) in run.adjacentPairs() {
            let length = RouteGeometry.distanceMeters(from: from.clCoordinate, to: to.clCoordinate)
            let pieces = Int((length / step).rounded(.up))
            if pieces > 1 {
                for index in 1..<pieces {
                    let point = RouteGeometry.interpolate(
                        from: from.clCoordinate,
                        to: to.clCoordinate,
                        fraction: Double(index) / Double(pieces)
                    )
                    result.append(RouteCoordinate(latitude: point.latitude, longitude: point.longitude))
                }
            }
            result.append(to)
        }
        return result
    }

    /// The places within `reach` of `route`, asked of `source` stretch by
    /// stretch. Those the hike already holds are among them.
    ///
    /// Throws only a cancellation. Every other failure is a stretch answered
    /// from the device's store and reported in ``Outcome/outage``.
    @concurrent
    static func search(
        along route: [RouteCoordinate],
        from source: any TrailPointSourcing,
        showing symbols: Set<TrailPlaceSymbol>,
        reaching reach: Double = TrailPlaceAnchor.touchedOffRouteMeters
    ) async throws -> Outcome {
        var found: [TrailPlace] = []
        var outage: CuratedTrailOutage?
        for area in areas(along: route, reaching: reach) {
            try Task.checkCancellation()
            do {
                found += try await source.places(near: area, showing: symbols)
            } catch {
                guard let refusal = CuratedTrailOutage(error) else { throw CancellationError() }
                outage = outage ?? refusal
                found += await source.cachedPlaces(
                    near: area,
                    showing: symbols,
                    limit: TrailPointQuery.maximumStoredResults
                )
            }
        }
        let wanted = found.filter { place in place.symbol.map(symbols.contains) ?? true }
        return Outcome(rows: kept(wanted, along: route, reaching: reach), outage: outage)
    }

    /// Of `found`, the ones within `reach` of the line, in walking order. One
    /// of each element first, because neighboring stretches overlap.
    static func kept(
        _ found: [TrailPlace],
        along route: [RouteCoordinate],
        reaching reach: Double = TrailPlaceAnchor.touchedOffRouteMeters
    ) -> [TrailPlaceRow] {
        TrailPlaceOrder.ordered(found.oneOfEachElement(), along: route).filter { row in
            row.offRouteMeters.map { $0 <= max(reach, TrailPlaceAnchor.touchedOffRouteMeters) } ?? false
        }
    }

    /// A stretch's bounding box, in degrees.
    ///
    /// Its longitudes are unwrapped: each new point is placed the short way
    /// from the one before, so a stretch across ±180° runs on past 180 and does
    /// not span the world. Only the center is brought back into range.
    private struct Box {
        var south: Double
        var west: Double
        var north: Double
        var east: Double
        var last: RouteCoordinate
        /// `last`'s longitude in the box's unwrapped frame.
        private var lastLongitude: Double

        init(_ point: RouteCoordinate) {
            south = point.latitude
            north = point.latitude
            west = point.longitude
            east = point.longitude
            last = point
            lastLongitude = point.longitude
        }

        mutating func include(_ point: RouteCoordinate) {
            let longitude = lastLongitude
                + RouteGeometry.normalizedLongitudeDelta(point.longitude - last.longitude)
            south = min(south, point.latitude)
            north = max(north, point.latitude)
            west = min(west, longitude)
            east = max(east, longitude)
            last = point
            lastLongitude = longitude
        }

        var center: CLLocationCoordinate2D {
            CLLocationCoordinate2D(
                latitude: (south + north) / 2,
                longitude: RouteGeometry.normalizedLongitude((west + east) / 2)
            )
        }

        /// Half the box's diagonal: the circle about its center that holds it.
        var radiusMeters: Double {
            RouteGeometry.distanceMeters(
                from: CLLocationCoordinate2D(latitude: south, longitude: west),
                to: CLLocationCoordinate2D(latitude: north, longitude: east)
            ) / 2
        }

        func area(margin: Double) -> CommunitySearchArea {
            CommunitySearchArea(coordinate: center, radiusMeters: radiusMeters + margin)
        }
    }
}

/// Which found places a hike does not already have. Two OpenStreetMap elements
/// are two places however near they stand, as a hut and its spring do. Only a
/// held place with no element to compare, the hiker's own or a GPX file's,
/// leaves out what is within ``TrailPlace/alreadyMarkedMeters`` of it.
nonisolated enum TrailPlaceHolding {
    static func unheld(_ found: [TrailPlace], by held: [TrailPlace]) -> [TrailPlace] {
        guard !held.isEmpty else { return found }
        let heldElements = Set(held.compactMap(\.osm?.element))
        return TrailPointRanking.excluding(held.filter { $0.osm == nil }, from: found).filter { place in
            guard let osm = place.osm else { return true }
            return !heldElements.contains(osm.element)
        }
    }

    /// The same for rows, in the order they came.
    static func unheld(_ found: [TrailPlaceRow], by held: [TrailPlace]) -> [TrailPlaceRow] {
        guard !held.isEmpty else { return found }
        let kept = Set(unheld(found.map(\.place), by: held).map(\.id))
        return found.filter { kept.contains($0.id) }
    }
}
