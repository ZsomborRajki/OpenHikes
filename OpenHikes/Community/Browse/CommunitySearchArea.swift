//
//  CommunitySearchArea.swift
//  OpenHikes
//
//  The piece of map a nearby answer is about: a circle and, when the map asked,
//  the rectangle of it the hiker could see.
//
//  Two shapes, because there are two servers. CloudKit's `distanceToLocation:`
//  takes a circle and tells nothing under about ten kilometers apart, so
//  ``radiusMeters`` is floored there. Overpass answers a box exactly, so it is
//  asked about ``visibleSpan``: the square around the floored circle was 4.8
//  times the map above a half-height sheet, and the rows nearest its center
//  were the trails under the sheet.
//
//  Numbers rather than Core Location's and MapKit's types, which are not
//  `Equatable`: an area is compared to tell whether a name and a list of rows
//  are about the same one.
//

import CoreLocation
import Foundation
import OpenHikesData

/// A place and a distance around it: what one nearby request covers.
nonisolated struct CommunitySearchArea: Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    /// How far out from the center the question reaches. Clamped by
    /// ``CommunityQueryPolicy`` for an area the map handed over.
    var radiusMeters: Double
    /// The rectangle of map the hiker could see when the question was put,
    /// centered on ``coordinate``. `nil` for an area the map did not hand over,
    /// such as a stretch of a route or the reach around a fix, which keeps the
    /// square around the circle. See ``CuratedTrailQuery/searchBoxes(for:)``.
    var visibleSpan: Span?

    init(coordinate: CLLocationCoordinate2D, radiusMeters: Double, visibleSpan: Span? = nil) {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        self.radiusMeters = radiusMeters
        self.visibleSpan = visibleSpan
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

nonisolated extension CommunitySearchArea {
    /// How tall and how wide a rectangle is, in degrees, edge to edge.
    struct Span: Equatable, Sendable {
        var latitudeDelta: Double
        var longitudeDelta: Double
    }

    /// Whether `point` stands in this area: inside ``visibleSpan`` when it
    /// carries one, and within ``radiusMeters`` of its center when it does not.
    /// The floored circle reaches well past the screen at a valley's zoom.
    ///
    /// Longitude is compared the short way round, so a view across the date
    /// line holds what stands on both sides of it.
    func contains(_ point: CLLocationCoordinate2D) -> Bool {
        guard let visibleSpan else {
            return RouteGeometry.distanceMeters(from: coordinate, to: point) <= radiusMeters
        }
        let east = RouteGeometry.normalizedLongitudeDelta(point.longitude - longitude)
        return abs(point.latitude - latitude) <= visibleSpan.latitudeDelta / 2
            && abs(east) <= visibleSpan.longitudeDelta / 2
    }
}
