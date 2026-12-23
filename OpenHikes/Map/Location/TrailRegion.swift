//
//  TrailRegion.swift
//  OpenHikes
//
//  The circle the system watches around the tracked trail, so that background
//  matching is armed only while the hiker is near it. A selection is kept
//  across launches, so without this every drive would wake the app.
//
//  A circle and not the trail's box, because the system can watch a circle: the
//  app is told of a crossing, and never holds or stores a position to compare.
//

import CoreLocation
import Foundation
import OpenHikesData

/// Not `Codable`: the system holds the geometry, and a launch asks it for the
/// answer.
nonisolated struct TrailRegion: Equatable, Sendable {
    /// How far outside the trail still counts as near it: a quarter of an
    /// hour's drive, so that a walk begun at the trailhead is matched from its
    /// first fix. A hiker further out loses only wakes they had no use for.
    static let slackMeters: CLLocationDistance = 10_000

    /// The largest circle worth registering. The app's own bound: CoreLocation
    /// publishes none for a ``CLMonitor`` condition. A trail that needs a
    /// larger one gets no condition, and monitoring stays armed.
    static let maximumRadiusMeters: CLLocationDistance = 100_000

    let latitude: Double
    let longitude: Double
    let radiusMeters: CLLocationDistance

    var center: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init(latitude: Double, longitude: Double, radiusMeters: CLLocationDistance) {
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = radiusMeters
    }

    /// The circle enclosing `route`, grown by `slack`.
    ///
    /// Built on ``TileBoundingBox``, because a route over the antimeridian has
    /// its east edge numerically west of its west edge.
    ///
    /// - Returns: `nil` for a route with no points, and for one past
    ///   ``maximumRadiusMeters``. Neither gets a condition, so monitoring stays
    ///   armed.
    init?(route: [CLLocationCoordinate2D], slackMeters slack: CLLocationDistance = slackMeters) {
        guard let box = TileBoundingBox(route: route) else { return nil }

        let centerLatitude = (box.southLat + box.northLat) / 2
        // CoreLocation wants a centre in `[-180, 180)`.
        let centerLongitude = RouteGeometry.normalizedLongitude(box.westLon + box.lonSpan / 2)

        // Half the box's diagonal. Its width is measured at its latitude
        // nearest the equator, where it is widest, so the radius errs towards
        // near.
        let widestLatitude = box.southLat <= 0 && box.northLat >= 0
            ? 0
            : min(abs(box.southLat), abs(box.northLat))
        let halfHeightMeters = (box.northLat - box.southLat) / 2 * RouteGeometry.metersPerDegreeLatitude
        let halfWidthMeters = box.lonSpan / 2
            * RouteGeometry.metersPerDegreeLongitude(atLatitude: widestLatitude)

        let radius = (halfHeightMeters * halfHeightMeters + halfWidthMeters * halfWidthMeters)
            .squareRoot() + slack
        guard radius <= Self.maximumRadiusMeters else { return nil }

        self.init(latitude: centerLatitude, longitude: centerLongitude, radiusMeters: radius)
    }
}
