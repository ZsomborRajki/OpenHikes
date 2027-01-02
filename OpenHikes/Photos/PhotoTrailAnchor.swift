//
//  PhotoTrailAnchor.swift
//  OpenHikes
//
//  Which point on the trail a photo taken right now belongs to, or none: the
//  live match while auto-follow has one, and otherwise wherever the hiker last
//  left the elevation graph's scrubber.
//
//  ``TrackerState/trackerDistance`` starts every hike at 0 as a *placeholder*,
//  and 0 is also the trailhead. So a live match counts at any distance, and a
//  scrub only once it has moved.
//
//  A scrub is a distance, read back from the profile. A live match is already a
//  point and is never read back: a pause adds no distance (see
//  ``RouteBoundary``), so its distance can name the fix before the pause too, a
//  drive away from the hiker.
//

import CoreLocation
import Foundation
import OpenHikesData

nonisolated enum PhotoTrailAnchor {
    /// A live match as ``TrackerState/liveMatch`` holds it.
    typealias LiveMatch = (distanceAlongRoute: Double, coordinate: CLLocationCoordinate2D)

    /// The coordinate to attach to a photo taken now, or `nil` to file it in
    /// the gallery without a place on the map: no profile yet, no position
    /// selected, or a route with too few points to give one.
    ///
    /// - Parameters:
    ///   - live: ``TrackerState/liveMatch``, a GPS match onto this route, if
    ///     there is one.
    ///   - scrubbed: ``TrackerState/trackerDistance``, which is 0 until moved.
    static func coordinate(
        profile: RouteProfile?,
        live: LiveMatch?,
        scrubbed: Double
    ) -> CLLocationCoordinate2D? {
        guard let profile else { return nil }
        if let live, live.distanceAlongRoute.isFinite, live.distanceAlongRoute >= 0,
           CLLocationCoordinate2DIsValid(live.coordinate) {
            return live.coordinate
        }
        guard scrubbed.isFinite, scrubbed > 0 else { return nil }
        return point(atDistance: scrubbed, on: profile)
    }

    /// Where a place added now would stand: the photograph's rule, or else the
    /// trailhead, where the graph shows an untouched tracker. A photo may go
    /// without a pin and a place may not.
    static func placeCoordinate(
        profile: RouteProfile?,
        live: LiveMatch?,
        scrubbed: Double
    ) -> CLLocationCoordinate2D? {
        coordinate(profile: profile, live: live, scrubbed: scrubbed)
            ?? profile.flatMap { point(atDistance: 0, on: $0) }
    }

    private static func point(atDistance distance: Double, on profile: RouteProfile) -> CLLocationCoordinate2D? {
        profile.coordinate(atDistance: distance).flatMap { CLLocationCoordinate2DIsValid($0) ? $0 : nil }
    }

    /// The coordinate for a photo taken while recording: the recorder's last
    /// accepted fix, which has passed ``RecordingFixPolicy`` and is on the line
    /// the photo will be shown against. Not the draft `Hike`'s `route`, which
    /// is empty until the recording stops.
    static func recordingCoordinate(_ point: RecordingPoint?) -> CLLocationCoordinate2D? {
        guard let point else { return nil }
        let coordinate = CLLocationCoordinate2D(
            latitude: point.latitude,
            longitude: point.longitude
        )
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        return coordinate
    }

    /// The coordinate for a photo taken while recording, at the moment its
    /// shutter fired. The camera delivers a picture only once Use Photo is
    /// tapped, and the walk goes on meanwhile.
    ///
    /// - With a fix accepted *after* the shutter, the walk's fixes either side
    ///   of it say where, by ``HikePhotoTimeline``'s rules: `nil` where the
    ///   walk cannot account for the moment.
    /// - A shutter further back than ``RecentRecordingFixes/retention`` is
    ///   `nil`: the fixes around it have been let go, and the oldest one kept
    ///   would read as the start of the walk.
    /// - Otherwise it is ``recordingCoordinate(_:)``'s answer, however old the
    ///   fix: a hiker standing still produces no new ones.
    ///
    /// - Parameters:
    ///   - shutter: When the camera says the picture was taken, if it said — see
    ///     ``CameraCaptureMetadata``.
    ///   - recent: The fixes the recorder has accepted lately, oldest first — see
    ///     ``RecentRecordingFixes``.
    ///   - latest: The recorder's last accepted fix on the current leg.
    static func recordingCoordinate(
        atShutter shutter: Date?,
        recent: [RecordingPoint],
        latest: RecordingPoint?
    ) -> CLLocationCoordinate2D? {
        guard let shutter, let newest = recent.last, newest.timestamp > shutter else {
            return recordingCoordinate(latest)
        }
        guard shutter >= newest.timestamp.addingTimeInterval(-RecentRecordingFixes.retention) else {
            return nil
        }
        guard let timeline = HikePhotoTimeline(route: recent.map(\.routeCoordinate)),
              let position = timeline.position(at: shutter),
              CLLocationCoordinate2DIsValid(position.coordinate)
        else { return nil }
        return position.coordinate
    }

    /// The same for a recording saved since, whose recent fixes are gone, by
    /// its line. A shutter after the last fix, or none, is at the last fix, as
    /// it is while the recording is on. One longer after Stop than
    /// ``HikePhotoTimeline/graceInterval`` is `nil`: nothing followed the hiker
    /// by then.
    static func savedRecordingCoordinate(
        atShutter shutter: Date?,
        along route: [RouteCoordinate],
        stoppedAt: Date?
    ) -> CLLocationCoordinate2D? {
        guard let timeline = HikePhotoTimeline(route: route) else { return nil }
        let followedUntil = max(stoppedAt ?? timeline.end, timeline.end)
        if let shutter, shutter > followedUntil.addingTimeInterval(HikePhotoTimeline.graceInterval) { return nil }
        return timeline.position(at: min(shutter ?? timeline.end, timeline.end))?.coordinate
    }
}
