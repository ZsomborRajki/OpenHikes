//
//  HikeSupportingTypes.swift
//  OpenHikes
//
//  Value types stored inline by SwiftData as part of a Hike, the
//  elevation-profile sample type derived from a route, and the coordinate
//  geometry every route-matching path shares.
//

import Algorithms
import CoreLocation
import Foundation

/// A record of one offline tile download for a hike, stored inline as part of
/// ``Hike/offlineDownloads``. A complete download stays compact by recomputing
/// its tile grid; a partial one records the keys that reached durable storage.
nonisolated public struct OfflineDownloadRecord: Codable, Hashable, Sendable {
    /// Tile provider the download used (namespaces the cache keys).
    public var providerID: String
    /// Deepest zoom level saved.
    public var maxZoom: Int
    /// Exact durable keys for a partial download. An empty array indicates
    /// that every tile in the deterministic grid was saved (complete download).
    public var savedTileKeys: [String]
    /// The box the download was planned from, which a complete record's grid is
    /// recomputed from.
    ///
    /// **Not the hike's route.** A trail can be redrawn after its map was
    /// saved, and a grid re-derived from the line it has *now* would claim
    /// tiles nobody fetched and abandon the ones that were. `nil` only on a
    /// record written before the box was kept, which falls back to the current
    /// route.
    public var footprint: OfflineDownloadFootprint?

    public init(
        providerID: String,
        maxZoom: Int,
        savedTileKeys: [String] = [],
        footprint: OfflineDownloadFootprint? = nil
    ) {
        self.providerID = providerID
        self.maxZoom = maxZoom
        self.savedTileKeys = savedTileKeys
        self.footprint = footprint
    }
}

/// The bounding box an offline download was planned over.
///
/// Longitude is a west edge and an eastward span rather than a `min`/`max`
/// pair, so a box across the antimeridian is the few kilometres it covers and
/// not the rest of the globe.
nonisolated public struct OfflineDownloadFootprint: Codable, Hashable, Sendable {
    public var southLat: Double
    public var northLat: Double
    /// West edge, in [-180, 180).
    public var westLon: Double
    /// Degrees east from `westLon` to the east edge, in [0, 360].
    public var lonSpan: Double

    public init(southLat: Double, northLat: Double, westLon: Double, lonSpan: Double) {
        self.southLat = southLat
        self.northLat = northLat
        self.westLon = westLon
        self.lonSpan = lonSpan
    }
}

/// One point on the elevation profile: metres from start vs. elevation in
/// metres.
///
/// Identified by its distance and not a `UUID`, because the chart's `ForEach`
/// diffs by `id`, and a fresh identity would make every rebuild of the same
/// route a wholesale replacement. ``repeatIndex`` completes it, since two
/// samples can share a distance: the fixes either side of a pause
/// (``RouteBoundary``), or two recorded at one place.
///
/// The index is counted once, over the route's own samples, so a sample keeps
/// it as a recording grows and when a long route is thinned to
/// ``RouteProfile/plottedSampleBudget``. An identity names one height for good.
nonisolated public struct ElevationSample: Identifiable, Equatable, Sendable {
    public struct Identity: Hashable, Sendable {
        public let distanceMeters: Double
        public let repeatIndex: Int
    }

    public var id: Identity { Identity(distanceMeters: distanceMeters, repeatIndex: repeatIndex) }
    public let distanceMeters: Double
    public let elevation: Double
    /// Whether a pause falls between this sample and the one plotted before it,
    /// which is what tells the two samples at a join apart.
    public let resumesAfterPause: Bool
    /// How many of the route's samples (its points with a height) before this
    /// one stand at the same distance. Only ``RouteProfile`` sets it, because
    /// only the whole route knows what came before.
    public let repeatIndex: Int

    init(distanceMeters: Double, elevation: Double, resumesAfterPause: Bool, repeatIndex: Int) {
        self.distanceMeters = distanceMeters
        self.elevation = elevation
        self.resumesAfterPause = resumesAfterPause
        self.repeatIndex = repeatIndex
    }
}

/// How a fix was moving, where Core Motion judged it was not on foot:
/// automotive, cycling or otherwise not walking
/// (``RecordingPoint/routeCoordinate``).
///
/// Read by ``RouteCarriedEnds`` alone, which finds the drive a recording was
/// left running through so *Edit Route* can offer to cut it off. No statistic,
/// chart, breakdown or export consults it. Do not remove it as little used:
/// Core Motion's judgement cannot be reconstructed after the fact, so a hike
/// recorded without the tag has lost it for good.
nonisolated public enum RouteMotion: String, Codable, Hashable, Sendable {
    case nonPedestrian = "nonPedestrian"
}

/// Where a track point's position came from, where it was not a measurement.
/// `nil` means measured.
///
/// `inferred` says that nothing was observed over the stretch *leading to* this
/// point: the line follows the mapped trail ``TrailMatcher`` bridged the gap
/// with, runs straight, or was drawn by the hiker in *Edit Route*. The mark
/// sits on the end of the stretch because that is the end that survives joining
/// consecutive legs.
nonisolated public enum RouteProvenance: String, Codable, Hashable, Sendable {
    case inferred = "inferred"
}

/// Why a track point does not continue the stretch before it. `nil` means that
/// it does.
///
/// `paused` says the recording was paused over the stretch *leading to* this
/// point, by the hiker, by Auto-Pause or by a GPX `<trkseg>` break. Not
/// ``RouteProvenance/inferred``: nothing was *meant* to be observed there, so
/// ``TrailMatcher/isGap(from:to:)`` never bridges it.
///
/// A paused leg is not distance, and it is not trail. It adds nothing to a
/// route's length (``RouteCoordinate/legMeters(from:)``), so on
/// ``RouteProfile``'s axis the two recorded pieces meet at one distance, and no
/// fix or place is ever matched onto it: a hiker in the car park the recording
/// drove through is not on the trail.
nonisolated public enum RouteBoundary: String, Codable, Hashable, Sendable {
    case paused = "paused"
}

/// A single Codable track point. Stored inline by SwiftData as part of ``Hike/route``.
nonisolated public struct RouteCoordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var elevation: Double?
    public var timestamp: Date?
    public var motion: RouteMotion?
    public var provenance: RouteProvenance?
    public var boundary: RouteBoundary?

    public init(
        latitude: Double,
        longitude: Double,
        elevation: Double? = nil,
        timestamp: Date? = nil,
        motion: RouteMotion? = nil,
        provenance: RouteProvenance? = nil,
        boundary: RouteBoundary? = nil
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.elevation = elevation
        self.timestamp = timestamp
        self.motion = motion
        self.provenance = provenance
        self.boundary = boundary
    }

    public init(_ coordinate: CLLocationCoordinate2D) {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }

    public var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Whether this point's position was reasoned about rather than measured.
    public var isInferred: Bool { provenance == .inferred }

    /// Whether the recording was paused over the stretch arriving at this
    /// point.
    public var isPauseBoundary: Bool { boundary == .paused }

    /// The length of the leg arriving at this point from `previous`: the
    /// great-circle distance between them, or nothing when a pause opened it
    /// (``RouteBoundary``). Every sum along a stored route takes its legs from
    /// here, or a hike's figures disagree with its chart.
    public func legMeters(from previous: Self) -> Double {
        isPauseBoundary ? 0 : RouteGeometry.distanceMeters(from: previous.clCoordinate, to: clCoordinate)
    }
}

nonisolated public extension [RouteCoordinate] {
    /// The route as Core Location coordinates, for the tile work that plans
    /// against them. Checks every 255 points whether the task doing it was
    /// cancelled, because a stored route can be tens of thousands of points and
    /// a hiker can walk away from all of that work. Never throws outside a
    /// task.
    func clCoordinates() throws(CancellationError) -> [CLLocationCoordinate2D] {
        var coordinates: [CLLocationCoordinate2D] = []
        coordinates.reserveCapacity(count)
        for (index, point) in enumerated() {
            if index.isMultiple(of: 255), Task.isCancelled { throw CancellationError() }
            coordinates.append(point.clCoordinate)
        }
        return coordinates
    }

    /// The length of the line through these points, in metres, less every leg a
    /// pause opened (``RouteCoordinate/legMeters(from:)``).
    var lengthMeters: Double {
        adjacentPairs().reduce(0) { total, leg in
            total + leg.1.legMeters(from: leg.0)
        }
    }
}

nonisolated public enum RouteGeometry {
    /// Mean earth radius, for the great-circle work below. Not the equatorial
    /// figure ``metersPerDegreeLatitude`` is rounded from, which differs by
    /// about 125 metres a degree.
    private static let earthRadiusMeters = 6_371_008.8

    /// Ground metres in one degree of latitude and, scaled by the cosine of the
    /// latitude, in one degree of longitude:
    /// ``Mercator/equatorialCircumferenceMeters`` over 360, rounded.
    ///
    /// A degree of latitude runs from about 110_570 m at the equator to 111_690
    /// m at the poles, so this is only for sizing a buffer much larger than
    /// that spread. Anything that has to be right on the ground goes through
    /// ``distanceMeters(from:to:)``.
    public static let metersPerDegreeLatitude: Double = 111_320

    /// Ground metres in one degree of longitude at `latitude` (in degrees), on
    /// the terms of ``metersPerDegreeLatitude``. It reaches zero at a pole, so
    /// a caller that divides by it keeps its own guard there.
    public static func metersPerDegreeLongitude(atLatitude latitude: Double) -> Double {
        metersPerDegreeLatitude * cos(latitude * .pi / 180)
    }

    /// Great-circle distance without allocating Core Location objects per leg.
    public static func distanceMeters(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D
    ) -> Double {
        let startLatitude = start.latitude * .pi / 180
        let endLatitude = end.latitude * .pi / 180
        let latitudeDelta = (end.latitude - start.latitude) * .pi / 180
        let longitudeDelta = normalizedLongitudeDelta(end.longitude - start.longitude) * .pi / 180
        let latitudeTerm = sin(latitudeDelta / 2)
        let longitudeTerm = sin(longitudeDelta / 2)
        let haversine = latitudeTerm * latitudeTerm
            + cos(startLatitude) * cos(endLatitude) * longitudeTerm * longitudeTerm
        let bounded = min(max(haversine, 0), 1)
        return 2 * earthRadiusMeters * atan2(sqrt(bounded), sqrt(1 - bounded))
    }

    /// The length of the line through `coordinates`: each consecutive pair's
    /// ``distanceMeters(from:to:)``, summed. Zero for fewer than two points.
    public static func lengthMeters(of coordinates: [CLLocationCoordinate2D]) -> Double {
        coordinates.adjacentPairs().reduce(0) { total, leg in
            total + distanceMeters(from: leg.0, to: leg.1)
        }
    }

    /// Local tangent-plane offset in metres. Accurate enough for projecting a
    /// fix onto nearby trail segments, while preserving the short direction
    /// across the antimeridian.
    public static func localOffset(
        from origin: CLLocationCoordinate2D,
        to coordinate: CLLocationCoordinate2D
    ) -> (x: Double, y: Double) {
        let latitudeRadians = origin.latitude * .pi / 180
        let longitudeDelta = normalizedLongitudeDelta(
            coordinate.longitude - origin.longitude
        )
        return (
            x: longitudeDelta * .pi / 180
                * earthRadiusMeters * cos(latitudeRadians),
            y: (coordinate.latitude - origin.latitude) * .pi / 180
                * earthRadiusMeters
        )
    }

    /// Where a fix falls on one segment, measured in the fix's own tangent
    /// plane so the projection is exact at the point that matters.
    public struct SegmentProjection {
        /// How far along the segment the closest point sits, clamped to
        /// `0...1` so a fix beyond either end projects onto that end rather
        /// than onto the segment's infinite extension.
        public let fraction: Double
        /// Distance from the fix to that closest point, in metres.
        public let offRouteMeters: Double
        /// The segment's local east/north components, pointing the way the
        /// segment runs. Kept as components so that only a caller that needs a
        /// direction pays for the `atan2`.
        public let dx: Double
        public let dy: Double

        public init(fraction: Double, offRouteMeters: Double, dx: Double, dy: Double) {
            self.fraction = fraction
            self.offRouteMeters = offRouteMeters
            self.dx = dx
            self.dy = dy
        }

        /// The compass bearing the segment runs on, in `0..<360`.
        public var bearingDegrees: Double { RouteGeometry.bearing(east: dx, north: dy) }
    }

    /// Projects `coordinate` onto the segment between `start` and `end`. Live
    /// follow (``RouteProfile``), trail matching, and surface and difficulty
    /// attribution all use this one, so that they agree on what is on the
    /// route.
    public static func project(
        _ coordinate: CLLocationCoordinate2D,
        onSegmentFrom start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D
    ) -> SegmentProjection {
        let startOffset = localOffset(from: coordinate, to: start)
        let endOffset = localOffset(from: coordinate, to: end)
        var dx = endOffset.x - startOffset.x
        // Each end is wrapped the short way round the fix on its own, so a
        // segment across the meridian opposite the fix has its ends at opposite
        // edges of the plane, and would run the long way round the world,
        // through the fix. A run east or west of more than half a turn is that,
        // and is taken the short way from where the start was put. Near the fix
        // nothing changes.
        let halfTurn = Double.pi * earthRadiusMeters * cos(coordinate.latitude * .pi / 180)
        if dx > halfTurn { dx -= 2 * halfTurn } else if dx < -halfTurn { dx += 2 * halfTurn }
        let dy = endOffset.y - startOffset.y
        let lengthSquared = dx * dx + dy * dy
        let fraction = lengthSquared > 0
            ? min(
                max(
                    -(startOffset.x * dx + startOffset.y * dy) / lengthSquared,
                    0
                ),
                1
            )
            : 0
        return SegmentProjection(
            fraction: fraction,
            offRouteMeters: hypot(
                startOffset.x + fraction * dx,
                startOffset.y + fraction * dy
            ),
            dx: dx,
            dy: dy
        )
    }

    public static func interpolate(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        fraction: Double
    ) -> CLLocationCoordinate2D {
        let bounded = min(max(fraction, 0), 1)
        let longitude = start.longitude
            + normalizedLongitudeDelta(end.longitude - start.longitude)
                * bounded
        return CLLocationCoordinate2D(
            latitude: start.latitude
                + (end.latitude - start.latitude) * bounded,
            longitude: normalizedLongitude(longitude)
        )
    }

    public static func normalizedLongitudeDelta(_ delta: Double) -> Double {
        var normalized = delta.truncatingRemainder(dividingBy: 360)
        if normalized > 180 { normalized -= 360 }
        if normalized < -180 { normalized += 360 }
        return normalized
    }

    /// Longitude brought back into `[-180, 180)`.
    public static func normalizedLongitude(_ longitude: Double) -> Double {
        var normalized = longitude.truncatingRemainder(dividingBy: 360)
        if normalized >= 180 { normalized -= 360 }
        if normalized < -180 { normalized += 360 }
        return normalized
    }

    /// The smallest absolute angle between two compass bearings, 0…180°. The
    /// watch's `WatchRouteTracker` writes its own inline, for the reason in
    /// `WatchGeodesy`'s header.
    public static func bearingDifference(_ first: Double, _ second: Double) -> Double {
        let delta = abs(first - second).truncatingRemainder(dividingBy: 360)
        return delta > 180 ? 360 - delta : delta
    }

    /// The compass bearing from `start` to `end`, in `0..<360`, read in
    /// `start`'s tangent plane (``localOffset(from:to:)``). The watch keeps its
    /// own in `WatchGeodesy`.
    public static func bearing(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D
    ) -> Double {
        let offset = localOffset(from: start, to: end)
        return bearing(east: offset.x, north: offset.y)
    }

    /// The compass bearing of a local east/north offset, in `0..<360`:
    /// north 0°, east 90°, west 270°. A zero offset reads as 0°.
    public static func bearing(east: Double, north: Double) -> Double {
        let degrees = atan2(east, north) * 180 / .pi
        // `atan2` answers −180…180; −0 and a rounding up to 360 both land on 0.
        let wrapped = degrees < 0 ? degrees + 360 : degrees
        return wrapped >= 360 ? 0 : wrapped
    }
}
