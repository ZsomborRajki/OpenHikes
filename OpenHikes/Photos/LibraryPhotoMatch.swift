//
//  LibraryPhotoMatch.swift
//  OpenHikes
//
//  Deciding which pictures in the system photo library are pictures of *this*
//  walk, and where on it each one belongs.
//
//  Time is the evidence and the route is the authority: ``HikePhotoTimeline``
//  gives the place on the trail for the second a photo was taken. The camera's
//  own position is used for two things:
//
//  - It corroborates. When it agrees with the walk, the match is as strong as
//    this app can make one.
//  - It disqualifies. A picture taken away from the route during the walk is
//    not one of it, however well the clock lines up.
//
//  It never overrides a good time match: one reading under the trees is worth
//  less than the walk's filtered fixes (``RecordingFixPolicy``). Within
//  ``LibraryPhotoMatcher/separationToleranceMeters`` the walk wins. Past it,
//  the photo is kept only where the camera is itself on the route.
//
//  A route with no clock places a photo within a ``HikeWalk`` instead, the
//  second entry point below. ``HikePhotoSearchPlan`` decides which one an asset
//  is put to.
//

import CoreLocation
import Foundation
import OpenHikesData

/// What the matching needs to know about one photo in the library. Not a
/// `PHAsset`, so the rules can be tested without a photo library.
nonisolated struct PhotoLibraryAsset: Equatable, Identifiable, Sendable {
    /// The library's own identifier, so a second scan can skip what a first one
    /// took.
    let localIdentifier: String
    let createdAt: Date
    /// The position the camera recorded, if any. A screenshot has none.
    let latitude: Double?
    let longitude: Double?

    var id: String { localIdentifier }

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        let candidate = CLLocationCoordinate2D(
            latitude: latitude,
            longitude: longitude
        )
        guard CLLocationCoordinate2DIsValid(candidate) else { return nil }
        return candidate
    }

    init(
        localIdentifier: String,
        createdAt: Date,
        coordinate: CLLocationCoordinate2D? = nil
    ) {
        self.localIdentifier = localIdentifier
        self.createdAt = createdAt
        latitude = coordinate?.latitude
        longitude = coordinate?.longitude
    }
}

/// One library photo that belongs to a hike, and the point on it to pin the
/// photo to.
nonisolated struct LibraryPhotoMatch: Equatable, Identifiable, Sendable {
    let asset: PhotoLibraryAsset
    let latitude: Double
    let longitude: Double
    let evidence: PhotoMatchEvidence
    /// How far the moment the photo was taken is from the nearest fix used to
    /// place it, which the review screen shows. Zero for a photo taken on a
    /// fix, and for one not placed by a fix at all.
    let secondsFromFix: TimeInterval

    var id: String { asset.localIdentifier }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

nonisolated enum LibraryPhotoMatcher {
    /// How far apart the walk's answer and the camera's own may be before they
    /// describe different places. Generous, because a phone's fix is much worse
    /// under tree cover or against a rock face, and the walk's point is itself
    /// interpolated.
    static let separationToleranceMeters: Double = 150

    /// How far off the route the camera's own position may be and still be
    /// snapped onto it. Tighter than ``separationToleranceMeters``, because
    /// nothing corroborates it here: only that the picture was taken during the
    /// walk, next to it.
    static let maximumOffRouteMeters: Double = 100

    /// The rules in the header, applied to one asset.
    ///
    /// The window is tested again here, because the `.place` fallback below
    /// needs no clock: a photograph taken on this trail a year later would be
    /// offered on its position alone.
    static func match(
        _ asset: PhotoLibraryAsset,
        timeline: HikePhotoTimeline,
        legs: RecordedRouteLegs
    ) -> LibraryPhotoMatch? {
        guard timeline.searchWindow.contains(asset.createdAt) else { return nil }
        let position = timeline.position(at: asset.createdAt)
        guard let camera = asset.coordinate else {
            // Nothing to corroborate with, so the clock decides alone. Inside a
            // GPS gap neither source can place the photo.
            guard let position else { return nil }
            return LibraryPhotoMatch(
                asset: asset,
                latitude: position.latitude,
                longitude: position.longitude,
                evidence: .time,
                secondsFromFix: position.secondsFromFix
            )
        }

        if let position {
            let separation = RouteGeometry.distanceMeters(
                from: camera,
                to: position.coordinate
            )
            if separation <= Self.separationToleranceMeters {
                return LibraryPhotoMatch(
                    asset: asset,
                    latitude: position.latitude,
                    longitude: position.longitude,
                    evidence: .timeAndPlace,
                    secondsFromFix: position.secondsFromFix
                )
            }
        }

        // Either the walk could not place the photo, or the camera disagrees
        // with where it did. The photo is kept only if the camera is on the
        // line the walk measured, not merely near one of its fixes — see
        // ``RecordedRouteLegs``.
        guard let nearest = legs.nearestPoint(to: camera),
              nearest.meters <= Self.maximumOffRouteMeters
        else { return nil }
        return LibraryPhotoMatch(
            asset: asset,
            latitude: nearest.coordinate.latitude,
            longitude: nearest.coordinate.longitude,
            evidence: .place,
            // Placed by position, so there is no fix it is an offset from.
            secondsFromFix: 0
        )
    }

    /// The rules above, for a walk that has a window and a covered stretch
    /// instead of a clock — see ``HikeWalkPhotoTimeline``.
    ///
    /// A walk cannot say where the hiker was to within a few seconds, so there
    /// is nothing for a camera's position to corroborate. It decides outright
    /// instead, if it is on ground the walk covered. A photograph with no
    /// position falls back to the walk's even progress.
    ///
    /// - Parameters:
    ///   - walk: The walk to place the photo within.
    ///   - profile: The route indexed by distance, as the live follow matches it.
    static func match(
        _ asset: PhotoLibraryAsset,
        walk: HikeWalkPhotoTimeline,
        profile: RouteProfile
    ) -> LibraryPhotoMatch? {
        guard walk.searchWindow.contains(asset.createdAt) else { return nil }

        if let camera = asset.coordinate {
            // Off the route, or on a stretch this walk never covered.
            //
            // Where the route passes the same ground twice, the camera is near
            // both legs, and the walk decides: a hiker who covered only the way
            // home photographed the way home. Near means within this matcher's
            // own radius, never the follow's narrower one, or a camera 84 m
            // from the covered leg would go to the other leg 69 m away.
            guard let nearest = profile.nearestPoint(
                to: camera,
                matchRadius: Self.maximumOffRouteMeters,
                preferring: walk.covers
            ),
                  nearest.offRouteMeters <= Self.maximumOffRouteMeters,
                  walk.covers(nearest.distanceAlongRoute)
            else { return nil }
            return LibraryPhotoMatch(
                asset: asset,
                latitude: nearest.coordinate.latitude,
                longitude: nearest.coordinate.longitude,
                evidence: .place,
                // Placed by position, so there is no fix it is an offset from.
                secondsFromFix: 0
            )
        }

        guard let distance = walk.distanceAlongRoute(at: asset.createdAt),
              let coordinate = profile.coordinate(atDistance: distance)
        else { return nil }
        return LibraryPhotoMatch(
            asset: asset,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            evidence: .walk,
            // Nothing was measured at this moment, and a number would read as
            // the precision of a fix that does not exist.
            secondsFromFix: 0
        )
    }
}
