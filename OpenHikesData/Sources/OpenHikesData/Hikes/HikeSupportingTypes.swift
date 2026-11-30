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

/// A record of one offline tile download for a hike. Stored inline by SwiftData
/// as part of ``Hike/offlineDownloads``. Complete downloads stay compact by
/// recomputing their tile grid; partial downloads record only the keys that
/// actually reached durable storage.
nonisolated public struct OfflineDownloadRecord: Codable, Hashable, Sendable {
    /// Tile provider the download used (namespaces the cache keys).
    public var providerID: String
    /// Deepest zoom level saved.
    public var maxZoom: Int
    /// Exact durable keys for a partial download. An empty array indicates
    /// that every tile in the deterministic grid was saved (complete download).
    public var savedTileKeys: [String]
    /// The box the download was planned from — what a complete record's grid
    /// is recomputed from.
    ///
    /// **Not the hike's route.** A trail can be redrawn after its map was
    /// saved, here or on another device, and a grid re-derived from the line
    /// it has *now* claims tiles nobody fetched while abandoning the ones that
    /// were. The box is fixed when the run is planned, so the claim stays with
    /// the bytes. `nil` only on a record written before the box was kept,
    /// which has nothing better to go on than the current route.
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

/// The bounding box an offline download was planned over, kept on its record
/// so its tile grid can be recomputed exactly however the route changes later.
///
/// Longitude is a west edge and an eastward span rather than a `min`/`max`
/// pair, so a box across the antimeridian round-trips as the few kilometres it
/// covers rather than the rest of the globe.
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

/// One point on the elevation profile: metres from start vs. elevation in metres.
///
/// Identified by its own distance rather than a per-instance `UUID`: the chart's
/// `ForEach` diffs the plotted samples by `id`, so a fresh identity per instance
/// made every rebuild of the same route diff as a wholesale replacement. Distance
/// along the route is identical across rebuilds, and costs nothing to derive,
/// where `UUID()` is allocated per sample.
///
/// Distance alone is not unique, so the identity carries ``repeatIndex`` too.
/// A pause puts two samples at one distance. A paused leg has no length (see
/// ``RouteBoundary``), so the fix before it and the fix after it stand at the
/// same distance, and the chart steps between their two heights there. And a
/// route short enough to be drawn whole keeps every point it has, so two fixes
/// recorded at one place, with no pause between them, share a distance too.
///
/// The index is the route's, not the plotted series': it is counted once,
/// over the route's own samples, and a sample keeps it wherever it is plotted.
/// Read off the route alone, it is as stable across rebuilds as the distance
/// is, a sample keeps it as a recording grows past it, and thinning a long
/// route to ``RouteProfile/plottedSampleBudget`` never renumbers what it
/// keeps. So an identity names one height for good. Where two samples fold
/// into one, the one whose height is kept keeps its identity.
nonisolated public struct ElevationSample: Identifiable, Equatable, Sendable {
    public struct Identity: Hashable, Sendable {
        public let distanceMeters: Double
        public let repeatIndex: Int
    }

    public var id: Identity { Identity(distanceMeters: distanceMeters, repeatIndex: repeatIndex) }
    public let distanceMeters: Double
    public let elevation: Double
    /// Whether a pause falls between this sample and the one plotted before
    /// it, which is what tells the two samples at a join apart. A stretch's
    /// climb does not read it: that is counted over every height, not along
    /// the plotted samples (see ``RouteProfile/climb(from:to:)``).
    public let resumesAfterPause: Bool
    /// How many of the route's samples (its points with a height) before this
    /// one stand at the same distance: 0 for nearly every sample, 1 for the
    /// second of two fixes at one place or for the fix a pause resumed on.
    /// Only ``RouteProfile`` sets it, because only the whole route knows what
    /// came before.
    public let repeatIndex: Int

    init(distanceMeters: Double, elevation: Double, resumesAfterPause: Bool, repeatIndex: Int) {
        self.distanceMeters = distanceMeters
        self.elevation = elevation
        self.resumesAfterPause = resumesAfterPause
        self.repeatIndex = repeatIndex
    }
}

/// How a fix was moving, where Core Motion judged it was not on foot.
///
/// ``RecordingPoint/routeCoordinate`` tags a fix `.nonPedestrian` when Core
/// Motion reports automotive, cycling or an otherwise non-walking activity,
/// and it is persisted with the route.
///
/// **Read by one thing so far**: ``RouteCarriedEnds``, which finds the drive
/// a recording was left running through so *Edit Route* can offer to cut it
/// off. No statistic, chart, breakdown or export consults it.
///
/// It was collected long before it was read, on purpose. A vehicle-assisted
/// stretch (a chairlift, a shuttle bus, the drive to a second trailhead)
/// distorts distance, speed and ascent for anyone whose walk included one,
/// and Core Motion's judgement cannot be reconstructed after the fact: a
/// hike recorded without the tag is unusable for anything built on it. So
/// the readers still to come, a stretch in the middle of a walk among them,
/// find it on every recording already made. Do not remove it as little
/// used.
nonisolated public enum RouteMotion: String, Codable, Hashable, Sendable {
    case nonPedestrian = "nonPedestrian"
}

/// Where a track point's position came from, where it was not a measurement.
///
/// A recording that loses its fixes — a phone in a pack, a wooded valley, a
/// suspended app — comes back with stretches nothing was observed across. The
/// route still has to be drawn through them, either along the mapped trail
/// ``TrailMatcher`` bridged the gap with or, failing that, as a straight line.
/// Both are inferences, and a route that does not say so reports a guess with
/// the same authority as a measurement.
///
/// Like ``RecordingPointFlags/inferred``, which is what writes it, this
/// describes the stretch *leading to* the point that carries it rather than
/// the point itself — the segment property has to live on one of its two ends,
/// and the end is the one that survives joining consecutive legs.
///
/// `nil` means measured.
nonisolated public enum RouteProvenance: String, Codable, Hashable, Sendable {
    case inferred = "inferred"
}

/// Why a track point does not continue the stretch before it.
///
/// A pause is the hiker's own decision to stop recording, so the ground
/// between the last fix before it and the first fix after it is not a lost
/// signal — nothing was *meant* to be observed there. That is why it is not
/// ``RouteProvenance/inferred``: the app has not reasoned about where the
/// hiker went, it has been told not to ask. ``TrailMatcher/isGap(from:to:)``
/// has always drawn that distinction live, refusing to bridge across a
/// resume; this is the same fact surviving into the saved route, where the
/// map, the elevation profile and the GPX export can each say it.
///
/// Like ``RouteProvenance``, it describes the stretch *leading to* the point
/// that carries it — the pause ended when this fix arrived — which is what
/// lets a boundary survive the join between two matched legs.
///
/// A paused leg is not distance, and it is not trail (#962). It adds nothing
/// to a route's length (``RouteCoordinate/legMeters(from:)``), so on
/// ``RouteProfile``'s axis the two recorded pieces meet at one distance, and
/// no fix is ever matched onto it: a hiker standing in the car park the
/// recording drove through is not on the trail. A GPX `<trkseg>` break is read
/// as one of these, and follows the same rule.
///
/// `nil` means the point continues the preceding segment.
nonisolated public enum RouteBoundary: String, Codable, Hashable, Sendable {
    case paused = "paused"
}

/// A single Codable track point. Stored inline by SwiftData as part of ``Hike/route``.
nonisolated public struct RouteCoordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var elevation: Double?
    public var timestamp: Date?
    /// How the fix was moving, where it was not on foot — see
    /// ``RouteMotion`` for what reads it.
    public var motion: RouteMotion?
    /// `nil` for a measured point — see ``RouteProvenance``.
    public var provenance: RouteProvenance?
    /// `nil` for a point that simply continues the one before it — see
    /// ``RouteBoundary``.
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
        motion = nil
        provenance = nil
        boundary = nil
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
    /// great-circle distance between them, or nothing when a pause opened it.
    ///
    /// One rule for every sum along a stored route — ``RouteProfile``'s axis,
    /// ``[RouteCoordinate]/lengthMeters``, ``HikeRouteStatistics`` — because a
    /// paused leg is not distance (see ``RouteBoundary``), and a sum that
    /// counted it would put a hike's figure and its chart a drive apart.
    public func legMeters(from previous: Self) -> Double {
        isPauseBoundary ? 0 : RouteGeometry.distanceMeters(from: previous.clCoordinate, to: clCoordinate)
    }
}

nonisolated public extension [RouteCoordinate] {
    /// The route as Core Location coordinates, for the tile work that plans
    /// against them — throwing as soon as the task doing it is cancelled.
    ///
    /// A stored route can be tens of thousands of points, and the callers are
    /// all work a hiker can walk away from: an offline download being planned,
    /// the storage a hike's tiles take being measured, and auto-save's
    /// corridor being built for a hike that is no longer selected. So the
    /// conversion checks in every 255 points rather than finishing a route
    /// nobody is waiting for. Outside a task `Task.isCancelled` is always
    /// `false`, and a synchronous caller never sees the throw.
    func clCoordinates() throws(CancellationError) -> [CLLocationCoordinate2D] {
        var coordinates: [CLLocationCoordinate2D] = []
        coordinates.reserveCapacity(count)
        for (index, point) in enumerated() {
            if index.isMultiple(of: 255), Task.isCancelled { throw CancellationError() }
            coordinates.append(point.clCoordinate)
        }
        return coordinates
    }

    /// The length of the line through these points, in metres — the sum
    /// ``RouteGeometry/lengthMeters(of:)`` takes, over a stored route, less
    /// every leg a pause opened.
    ///
    /// A pause, or a GPX file's break between two `<trkseg>`s, is not
    /// distance: the ground across it was crossed by car or by lift, or not
    /// at all, and the recorder and the watch leave it out of a walk's
    /// length. Summed by ``RouteCoordinate/legMeters(from:)``, the rule
    /// ``RouteProfile`` measures its axis with, so an imported hike's distance
    /// and its chart are one number.
    var lengthMeters: Double {
        adjacentPairs().reduce(0) { total, leg in
            total + leg.1.legMeters(from: leg.0)
        }
    }
}

nonisolated public enum RouteGeometry {
    /// Mean earth radius, for the great-circle work below. Deliberately not
    /// the figure ``metersPerDegreeLatitude`` is rounded from: a distance
    /// between two fixes wants the mean radius, a padding buffer wants the
    /// equatorial one, and the two differ by about 125 metres a degree.
    private static let earthRadiusMeters = 6_371_008.8

    /// Ground metres in one degree of latitude — and, scaled by the cosine of
    /// the latitude, in one degree of longitude.
    ///
    /// ``Mercator/equatorialCircumferenceMeters`` over 360, rounded, which is
    /// strictly a degree of *longitude* at the equator. A degree of latitude
    /// isn't constant on an oblate earth — roughly 110_570 m at the equator
    /// against 111_690 m at the poles — and this one figure stands in for
    /// both. So it is only for sizing a buffer already an order of magnitude
    /// larger than that spread: ``TileBoundingBox/padded(byMeters:)``, the
    /// radius ``TrailRegion`` registers, the one ``CommunityQueryPolicy``
    /// reads off the visible span, and the box ``CuratedTrailQuery``
    /// circumscribes a search area with. Anything that has to be right on the
    /// ground goes through ``distanceMeters(from:to:)`` instead.
    public static let metersPerDegreeLatitude: Double = 111_320

    /// Ground metres in one degree of longitude at `latitude` (in degrees):
    /// ``metersPerDegreeLatitude`` scaled by the latitude's cosine, so on the
    /// same terms and for the same buffers. It reaches zero at a pole, so a
    /// caller that divides by it keeps its own guard there.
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
        /// segment runs. Kept as components rather than a bearing so the
        /// `atan2` is paid only by the callers that need a direction, not by
        /// every segment scanned on every published fix.
        public let dx: Double
        public let dy: Double

        public init(fraction: Double, offRouteMeters: Double, dx: Double, dy: Double) {
            self.fraction = fraction
            self.offRouteMeters = offRouteMeters
            self.dx = dx
            self.dy = dy
        }

        /// The compass bearing the segment runs on, in `0..<360`: the
        /// components read through ``RouteGeometry/bearing(east:north:)``.
        public var bearingDegrees: Double { RouteGeometry.bearing(east: dx, north: dy) }
    }

    /// Projects `coordinate` onto the segment between `start` and `end`.
    ///
    /// Live auto-follow (``RouteProfile``), trail matching, and surface and
    /// difficulty attribution all need the same answer. One implementation
    /// means a fix can't be judged on-route by one of them and off-route by
    /// another.
    public static func project(
        _ coordinate: CLLocationCoordinate2D,
        onSegmentFrom start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D
    ) -> SegmentProjection {
        let startOffset = localOffset(from: coordinate, to: start)
        let endOffset = localOffset(from: coordinate, to: end)
        var dx = endOffset.x - startOffset.x
        // Each end is wrapped the short way round the fix on its own, which
        // keeps the segment whole unless it straddles the meridian opposite
        // the fix. One that does has its ends wrapped to opposite edges of
        // the plane, and the difference runs the long way round the world,
        // through the fix: a trail half a world away read as underfoot
        // (#1439). A run east or west of more than half a turn of longitude
        // is that, so it is taken the short way from where the start was
        // put. Near the fix the two ends are never half a turn apart, so
        // nothing there changes, except right beside a pole, where the plane
        // is degenerate with or without this.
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
    ///
    /// The one copy. ``TileBoundingBox`` and ``TrailRegion`` each grew their
    /// own, and one of those had drifted into a different arrangement of the
    /// same arithmetic — agreeing with this one everywhere either is called,
    /// which is exactly the kind of agreement that holds until it doesn't.
    /// `CuratedTrailQuery` grew a fourth after those two were folded, in yet
    /// another arrangement, and it was folded the same way.
    public static func normalizedLongitude(_ longitude: Double) -> Double {
        var normalized = longitude.truncatingRemainder(dividingBy: 360)
        if normalized >= 180 { normalized -= 360 }
        if normalized < -180 { normalized += 360 }
        return normalized
    }

    /// The smallest absolute angle between two compass bearings, 0…180°.
    ///
    /// The one copy on the phone: ``RouteProfile`` asks it whether a segment
    /// runs the way the hiker is heading, and the recorder's fix policy asks
    /// it whether the hiker has turned. The watch's `WatchRouteTracker` writes
    /// its own inline, for the reason `WatchGeodesy` keeps its own geodesy —
    /// see that file's header.
    public static func bearingDifference(_ first: Double, _ second: Double) -> Double {
        let delta = abs(first - second).truncatingRemainder(dividingBy: 360)
        return delta > 180 ? 360 - delta : delta
    }

    /// The compass bearing from `start` to `end`, in `0..<360`, read in
    /// `start`'s tangent plane (``localOffset(from:to:)``).
    ///
    /// The one copy on the phone, with ``SegmentProjection/bearingDegrees``
    /// reading the same arithmetic: ``RouteProfile``'s course tie-break and
    /// the junction finder's lines in and out answer in the same range, so
    /// a bearing from one can be compared with one from the other. The watch
    /// keeps its own in `WatchGeodesy`, for the reason that file's header
    /// gives.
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
