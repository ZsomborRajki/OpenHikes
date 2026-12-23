//
//  HikePhotoTimeline.swift
//  OpenHikes
//
//  Where the hiker was at a given moment, for a photograph taken with the
//  system camera while OpenHikes was closed: the route stamps each position
//  with the second it was measured, and the photograph carries the second it
//  was taken.
//
//  It refuses to answer where the walk cannot say:
//
//  - Before the start, after the end, and inside a gap with no fixes, a photo
//    is placed only within ``graceInterval`` of a fix. Past that a point on the
//    line drawn across a gap is one nobody walked.
//  - Nothing is interpolated across a pause, however short. Each side is the
//    end of a segment, held to the same grace.
//  - A pause whose two ends are one place is a stop, at a hut or a summit,
//    where most of a hike's pictures are taken. Within ``stopSpanMeters`` the
//    nearer end holds with no limit of time.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated struct HikePhotoTimeline: Sendable {
    /// How far outside a fix a photograph can be taken and still be placed at
    /// it. Five minutes is about a quarter of a kilometer at walking pace, the
    /// largest error worth offering: past it the pin says where the route runs
    /// and not where the picture was taken.
    static let graceInterval: TimeInterval = 300

    /// How far apart the two ends of a pause may be and still be one place.
    /// Wider than the area Auto-Pause calls a stop
    /// (``AutoPausePolicy/stopRadiusMeters``), so that the first fix of the
    /// walk away is still inside it, and so that a pause by hand at a hut,
    /// resumed on its other side, is a stop too.
    static let stopSpanMeters = 100.0

    /// One timestamped position from the walk. Latitude and longitude rather
    /// than a `CLLocationCoordinate2D`, which is not `Equatable`.
    struct Fix: Equatable, Sendable {
        let timestamp: Date
        let latitude: Double
        let longitude: Double
        /// Which continuous recording segment supplied this fix. Assigned in
        /// route order before filtering or sorting: a resume can be dropped or
        /// moved, and fixes from different segments still must not be joined.
        let segment: Int

        var coordinate: CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
    }

    /// Where the hiker was at a moment, and how much of that is inference.
    struct Position: Equatable, Sendable {
        let latitude: Double
        let longitude: Double
        /// Seconds between the moment asked about and the nearest fix used to
        /// answer, so a match can say how far it was interpolated.
        let secondsFromFix: TimeInterval

        var coordinate: CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
    }

    /// Ascending by timestamp, one entry per distinct timestamp.
    let fixes: [Fix]

    /// The first and last moment the walk itself accounts for.
    var start: Date { fixes[0].timestamp }
    var end: Date { fixes[fixes.count - 1].timestamp }

    /// Every moment a photograph of this walk could carry, the grace at both
    /// ends included. The photo library is queried with this range.
    var searchWindow: ClosedRange<Date> {
        let earliest = start.addingTimeInterval(-Self.graceInterval)
        let latest = end.addingTimeInterval(Self.graceInterval)
        return earliest...latest
    }

    /// `nil` for a route with no timestamps at all.
    ///
    /// Sorted rather than assumed sorted: an imported route is whatever the
    /// file said, and one point out of order would break every binary search
    /// below.
    init?(route: [RouteCoordinate]) {
        var stamped: [Fix] = []
        stamped.reserveCapacity(route.count)
        // Numbered before dropping untimestamped points: a pause on one still
        // separates the fixes either side of it.
        for (segment, piece) in route.trailRuns.pieces.enumerated() {
            for point in route[piece] {
                guard let timestamp = point.timestamp else { continue }
                stamped.append(
                    Fix(
                        timestamp: timestamp,
                        latitude: point.latitude,
                        longitude: point.longitude,
                        segment: segment
                    )
                )
            }
        }
        guard !stamped.isEmpty else { return nil }
        // Only the first of any duplicate is kept: two fixes sharing a second
        // would make the interpolation divide by zero, and a GPX writer that
        // rounds to whole seconds produces them routinely. The next surviving
        // fix still carries its segment, which keeps a pause intact.
        fixes = stamped
            .sorted(by: { $0.timestamp < $1.timestamp })
            .lazy
            .chunked(by: { $0.timestamp == $1.timestamp })
            .compactMap(\.first)
    }

    /// Where the hiker was at `date`, or `nil` when the walk cannot say.
    func position(at date: Date) -> Position? {
        if date <= start {
            return endPosition(fixes[0], offsetTo: date)
        }
        if date >= end {
            return endPosition(fixes[fixes.count - 1], offsetTo: date)
        }
        let index = pairIndex(containing: date)
        let earlier = fixes[index]
        let later = fixes[index + 1]
        let gap = later.timestamp.timeIntervalSince(earlier.timestamp)
        let sinceEarlier = date.timeIntervalSince(earlier.timestamp)
        let untilLater = later.timestamp.timeIntervalSince(date)
        // A paused leg is not a stretch of the walk, so there is no line to
        // interpolate along.
        if earlier.segment != later.segment {
            let nearer = sinceEarlier <= untilLater ? earlier : later
            // Unless the pause went nowhere: then the picture was taken at the
            // stop, however long it lasted.
            let span = RouteGeometry.distanceMeters(from: earlier.coordinate, to: later.coordinate)
            guard span > Self.stopSpanMeters else {
                return Position(
                    latitude: nearer.latitude,
                    longitude: nearer.longitude,
                    secondsFromFix: min(sinceEarlier, untilLater)
                )
            }
            return endPosition(nearer, offsetTo: date)
        }
        let secondsFromFix = min(sinceEarlier, untilLater)
        // The route across a gap is unknown, however straight the line drawn
        // over it looks.
        guard secondsFromFix <= Self.graceInterval else { return nil }
        let coordinate = RouteGeometry.interpolate(
            from: earlier.coordinate,
            to: later.coordinate,
            fraction: sinceEarlier / gap
        )
        return Position(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            secondsFromFix: secondsFromFix
        )
    }

    /// A photograph outside a recorded segment, placed at the end nearest to
    /// it, but only while that end is within the grace.
    private func endPosition(_ fix: Fix, offsetTo date: Date) -> Position? {
        let offset = abs(date.timeIntervalSince(fix.timestamp))
        guard offset <= Self.graceInterval else { return nil }
        return Position(
            latitude: fix.latitude,
            longitude: fix.longitude,
            secondsFromFix: offset
        )
    }

    /// The index `i` with `fixes[i].timestamp <= date < fixes[i +
    /// 1].timestamp`. Only called for a `date` strictly inside the span, which
    /// is what makes `i` and `i + 1` safe to index.
    private func pairIndex(containing date: Date) -> Int {
        fixes.partitioningIndex { $0.timestamp > date } - 1
    }
}

extension Hike {
    /// Whether it is worth offering to look through the photo library for
    /// pictures of this walk: `route` is stamped, or a finished walk goes along
    /// it.
    ///
    /// `route` is the hike's line as its screen read it (``ShownLine``). Every
    /// point of it can be read, and hashed, so a body asks through
    /// ``PhotoMatchAvailability``.
    func canMatchLibraryPhotos(along route: [RouteCoordinate]) -> Bool {
        route.contains { $0.timestamp != nil } || hasWalkPhotoTimeline(along: route)
    }

    /// The library assets already imported into this hike, so a second scan
    /// offers only what a first one didn't take.
    var importedPhotoAssetIdentifiers: Set<String> {
        Set(photos.compactMap(\.assetLocalIdentifier))
    }

    /// The photo this hike already holds for a library asset, if it holds one.
    /// Asked for a single asset as it is about to be written, because the
    /// picker has no list of offers to filter.
    func importedPhoto(forAsset localIdentifier: String) -> HikePhoto? {
        photos.first { $0.assetLocalIdentifier == localIdentifier }
    }
}
