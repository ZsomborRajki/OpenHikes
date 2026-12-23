//
//  CommonsTrailPhotos.swift
//  OpenHikes
//
//  Which of the photographs Commons has near a route are photographs of the
//  walk, and which dozen of those to show.
//
//  **On the line, or not at all.** A circle around a stretch of trail also
//  holds the village, the road and the survey tiles of all of it. So the camera
//  has to have stood within ``LibraryPhotoMatcher/maximumOffRouteMeters`` of
//  the line, and the photograph is pinned on it, as ``PickedPhotoPlacement``
//  pins one from the hiker's library.
//
//  **Spread along the walk.** People photograph summits and lake shores, dozens
//  of files each, and the forest between hardly at all. So the route is cut
//  into as many equal lengths as there are photographs to show, each gives the
//  one whose camera stood closest to the line, and only then is any length
//  allowed a second. And spread among the people who took them: see
//  ``CommonsTrailPhotos/perAuthorLimit``.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

nonisolated enum CommonsTrailPhotos {
    /// How far from the line a camera may have stood.
    static let corridorMeters = LibraryPhotoMatcher.maximumOffRouteMeters

    /// How much of the line one geosearch covers, in meters of radius before
    /// the corridor is added. Small, because a geosearch stops at
    /// ``CommonsPhotoQuery/geosearchLimit`` files: every 7 × 6 km tile over the
    /// Berchtesgaden box answered its full 500.
    static let stretchRadiusMeters: Double = 1000

    /// The most geosearches one route makes, and the widest circle Commons
    /// takes.
    static let maximumAreas = 16
    static let maximumRadiusMeters: Double = 10_000

    /// How many photographs one route shows: about one a kilometer on a
    /// ten-kilometer walk.
    static let photoLimit = 12

    /// The most places in the strip one photographer may take while somebody
    /// else's photograph could take one instead. Along the Königssee shore,
    /// seven of the twelve first chosen were one uploader's run of the same
    /// road, a frame a minute.
    static let perAuthorLimit = 3

    /// One file, standing on the line.
    struct Placed: CommonsPaged, Equatable, Sendable {
        var pageID: Int
        /// The point on the line nearest where the camera stood: the pin.
        var latitude: Double
        var longitude: Double
        /// How far along the route that point is, in meters.
        var distanceAlongRoute: Double
        /// How far off the line the camera stood, in meters.
        var offRouteMeters: Double

        var coordinate: CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }

        /// The page and its pin, which is all a download needs to know.
        var spot: CommonsPhotoCandidate {
            CommonsPhotoCandidate(pageID: pageID, latitude: latitude, longitude: longitude)
        }
    }

    /// The circles one route's geosearches ask about, in walking order.
    static func areas(along route: [RouteCoordinate]) -> [CommunitySearchArea] {
        TrailPlaceCorridorSearch.areas(
            along: route,
            stretchRadius: stretchRadiusMeters,
            margin: corridorMeters,
            maximumAreas: maximumAreas,
            ceiling: maximumRadiusMeters
        )
    }

    /// The candidates whose camera stood within ``corridorMeters`` of the line,
    /// each once, pinned to the nearest point on it.
    ///
    /// Projected within the corridor's own radius, never the narrower one a
    /// walk is followed by: a camera 85 m from one leg would be answered 102 m
    /// off by another nearer the start, and dropped.
    static func placed(_ candidates: [CommonsPhotoCandidate], on profile: RouteProfile) -> [Placed] {
        candidates.uniqued(on: \.pageID).compactMap { candidate in
            guard let nearest = profile.nearestPoint(
                to: candidate.coordinate,
                matchRadius: corridorMeters,
                preferring: { _ in false }
            ),
                  nearest.offRouteMeters <= corridorMeters,
                  let pin = profile.coordinate(atDistance: nearest.distanceAlongRoute)
            else { return nil }
            return Placed(
                pageID: candidate.pageID,
                latitude: pin.latitude,
                longitude: pin.longitude,
                distanceAlongRoute: nearest.distanceAlongRoute,
                offRouteMeters: nearest.offRouteMeters
            )
        }
    }

    /// At most `limit` of `placed`, spread along a route of `length` meters and
    /// returned in walking order. Ties go to the lower page id, so the same
    /// answer always draws the same strip.
    static func spread(_ placed: [Placed], limit: Int, over length: Double) -> [Placed] {
        picker(limit: limit, over: length).spread(placed)
    }

    /// At most `limit` of `placed`, spread as ``spread(_:limit:over:)`` spreads
    /// them, each photographer held to ``perAuthorLimit``. What is held back
    /// fills only stretches nothing chosen stands on.
    ///
    /// - Parameter authors: Who took each file, by page id, for the files whose
    ///   page names somebody.
    static func chosen(
        _ placed: [Placed],
        authors: [Int: String],
        limit: Int,
        over length: Double
    ) -> [Placed] {
        picker(limit: limit, over: length).chosen(placed, authors: authors)
    }

    private static func picker(limit: Int, over length: Double) -> CommonsPhotoPicker<Placed, Int> {
        CommonsPhotoPicker(
            limit: limit,
            bucket: { stretch(of: $0, limit: limit, over: length) },
            isBetter: closerToTheLine,
            isBetterInBucket: { lhs, rhs, _ in closerToTheLine(lhs, rhs) },
            isShownBefore: walkingOrder
        )
    }

    /// Which of `limit` equal lengths of a route `length` meters long a
    /// photograph stands on.
    private static func stretch(of photo: Placed, limit: Int, over length: Double) -> Int {
        min(Int(photo.distanceAlongRoute / (max(length, 1) / Double(limit))), limit - 1)
    }

    private static func closerToTheLine(_ lhs: Placed, _ rhs: Placed) -> Bool {
        lhs.offRouteMeters == rhs.offRouteMeters ? lhs.pageID < rhs.pageID : lhs.offRouteMeters < rhs.offRouteMeters
    }

    private static func walkingOrder(_ lhs: Placed, _ rhs: Placed) -> Bool {
        lhs.distanceAlongRoute == rhs.distanceAlongRoute
            ? lhs.pageID < rhs.pageID
            : lhs.distanceAlongRoute < rhs.distanceAlongRoute
    }
}
