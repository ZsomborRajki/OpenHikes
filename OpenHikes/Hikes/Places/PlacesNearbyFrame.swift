//
//  PlacesNearbyFrame.swift
//  OpenHikes
//
//  Where *Places Nearby* points the map when it opens, and so what its first
//  search asks about: the walk recorded so far and the hiker, with room around
//  both.
//
//  Never wider than one search can ask about
//  (``TrailPointQuery/maximumRadiusMeters``): a longer line gives way to the
//  hiker's own surroundings.
//

import CoreLocation
import MapKit
import OpenHikesData

enum PlacesNearbyFrame {
    /// The narrowest frame, across either side: the first minutes of a walk are
    /// a line a few hundred meters long.
    static let minimumSpanMeters: CLLocationDistance = 2000

    /// Room around the line, so the ends of the walk are not on the frame's
    /// edge.
    static let padding = 1.4

    /// The region to show and search, or `nil` with neither a walk nor a
    /// position to frame.
    static func region(
        line: [CLLocationCoordinate2D],
        position: CLLocationCoordinate2D?
    ) -> MKCoordinateRegion? {
        var points = line
        if let position { points.append(position) }
        guard let focus = position ?? points.last else { return nil }
        let framed = fitted(points)
        guard CommunityQueryPolicy.visibleRadiusMeters(for: framed) <= TrailPointQuery.maximumRadiusMeters else {
            return fitted([focus])
        }
        return framed
    }

    /// The circle the first search asks about, before the camera has arrived at
    /// `region`.
    ///
    /// A circle with no rectangle, so the square around it is asked about,
    /// which is about the map the hiker sees above the sheet's middle detent.
    /// The frame's own rectangle would leave the map either side of a long,
    /// narrow walk unasked.
    static func area(of region: MKCoordinateRegion) -> CommunitySearchArea {
        CommunitySearchArea(
            coordinate: region.center,
            radiusMeters: CommunityQueryPolicy.visibleRadiusMeters(for: region)
        )
    }

    /// `points` padded, and widened to the minimum. MapKit's own bounds,
    /// because four `min`s and `max`es would span the world across the
    /// antimeridian.
    private static func fitted(_ points: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        var coordinates = points
        let bounds = MKCoordinateRegion(
            MKPolyline(coordinates: &coordinates, count: coordinates.count).boundingMapRect
        )
        let latitudeMeters = bounds.span.latitudeDelta * RouteGeometry.metersPerDegreeLatitude * padding
        let longitudeMeters = bounds.span.longitudeDelta
            * RouteGeometry.metersPerDegreeLongitude(atLatitude: bounds.center.latitude) * padding
        return MKCoordinateRegion(
            center: bounds.center,
            latitudinalMeters: max(latitudeMeters, minimumSpanMeters),
            longitudinalMeters: max(longitudeMeters, minimumSpanMeters)
        )
    }
}
