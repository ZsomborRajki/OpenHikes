//
//  HikeRecorder+PlaceName.swift
//  OpenHikes
//
//  The name a recording is offered: the town it started in, the trail it
//  mostly followed, a word for a loop, and the day. ``RecordingTitle`` puts
//  the parts in order; this finds them.
//
//  The town is asked for once, at the first fix: Stop can only offer a name it
//  already has, and a trailhead is where a phone is likeliest to have signal.
//  A failed answer is not asked for again.
//
//  It waits in ``HikeRecorder/startPlaceName`` until the hike is saved. The
//  draft is a mirrored row and the Live Activity's title, so renaming it would
//  be an upload and a Lock Screen changing under the hiker.
//

import CoreLocation
import Foundation
import OpenHikesData

extension HikeRecorder {
    /// The name to offer this walk, or `nil` when it has neither a trail nor a
    /// town to be named for, which leaves the draft's own: the time of day and
    /// the date.
    ///
    /// - Parameters:
    ///   - totalMeters: The live distance while the walk runs, the prepared
    ///     one at the save.
    ///   - shape: The shape of the line, live or prepared likewise. Said only
    ///     beside a trail's name.
    ///   - startedAt: When it started, or `nil` for no walk at all.
    func suggestedTitle(
        forDistance totalMeters: Double,
        shape: RouteShape?,
        startedAt: Date?
    ) -> String? {
        guard let startedAt else { return nil }
        let trail = trailNames.dominantName(of: totalMeters)
        return RecordingTitle.title(
            city: startPlaceName,
            trail: trail,
            shape: trail == nil ? nil : shape,
            date: startedAt
        )
    }

    /// What the walk would be named if it ended now, read when the hiker asks
    /// to stop. Never read from a `body`: ``RecordingStats/distanceMeters``
    /// changes on every accepted fix. It also copies the line drawn so far,
    /// once a tap.
    func suggestedTitle() async -> String? {
        let distance = stats.distanceMeters
        // Only a walk a trail names is said to be a loop.
        let shape = trailNames.dominantName(of: distance) == nil
            ? nil
            : await Self.shapeOffMain(of: trace.recordedCoordinates, pausedLegs: accumulator.pausedLegs)
        return suggestedTitle(forDistance: distance, shape: shape, startedAt: sessionStartedAt)
    }

    /// The shape of the live line, off the main actor: a long walk's line is
    /// twenty thousand samples, and the alert it names waits on it.
    @concurrent
    nonisolated static func shapeOffMain(
        of line: [CLLocationCoordinate2D],
        pausedLegs: [RouteShape.PausedLeg]
    ) async -> RouteShape? {
        assertOffMainThread("A recording's shape must be read off the main thread")
        return RouteShape.of(line, pausedLegs: pausedLegs)
    }

    /// Asks what town this recording started in, the first time it is called
    /// for a recording with a coordinate. Called with every accepted fix and
    /// with a recovered walk's first point.
    ///
    /// An answer that lands after its recording was saved or discarded is
    /// dropped, or it would name a walk somewhere else.
    func nameStartPlace(at coordinate: CLLocationCoordinate2D?) {
        guard let placeNames,
              let coordinate,
              !hasAskedForStartPlace,
              let askingSessionID = sessionID else { return }
        hasAskedForStartPlace = true
        Task { [weak self] in
            let city = await placeNames.cityName(at: coordinate)
            guard let self, sessionID == askingSessionID else { return }
            startPlaceName = city
        }
    }
}
