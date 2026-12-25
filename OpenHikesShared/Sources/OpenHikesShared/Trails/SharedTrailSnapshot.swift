//
//  SharedTrailSnapshot.swift
//  OpenHikesShared
//
//  The payload the app writes and the widgets read. Only the app assembles
//  it: nothing downstream recomputes geometry or matching.
//

import Foundation

/// The trail widgets' timeline kinds. Both draw one entry, so whatever asks
/// WidgetKit for a redraw asks for every kind in ``all``.
public enum TrailWidgetKind {
    public static let id = "TrailWidget"
    public static let statsID = "TrailStatsWidget"
    public static let all = [id, statsID]
}

public struct SharedTrailSnapshot: SharedPayload, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int

    public var hikeID: UUID
    public var title: String
    public var tintHex: String
    public var totalDistanceMeters: Double
    public var elevationLowMeters: Double?
    public var elevationHighMeters: Double?
    /// Cumulative climb over the whole route, not `high - low`.
    public var elevationGainMeters: Double?
    public var elevationLossMeters: Double?
    /// The route's heights at even steps of its length, enough to draw the
    /// shape of the climb and not to measure it. `nil` for a route with no
    /// heights.
    ///
    /// Optional, so that a payload written before the field existed still
    /// decodes: the widget reads what the last launch left until the app runs
    /// again.
    public var elevationProfileMeters: [Double]? // swiftlint:disable:this discouraged_optional_collection
    /// The indices into ``elevationProfileMeters`` of the heights a pause
    /// arrives at, in order, where no slope is drawn. `nil` for a route with no
    /// pause, and from an older writer.
    public var elevationProfilePauseIndices: [Int]? // swiftlint:disable:this discouraged_optional_collection
    /// Decimated route, in order: see
    /// ``line(of:cutAt:maxPoints:pauseBudget:coordinate:)``.
    public var polyline: [CodableCoordinate]
    /// The indices into ``polyline`` of the points a pause arrives at, in
    /// order. A pause the decimation folded into a leg with walking in it is
    /// not named.
    public var pauseIndices: [Int]
    public var liveFix: LiveFix?
    /// The walk under way along this trail, if there is one. While it is
    /// present the percentage in ``statusText`` is coverage, not position.
    public var walk: Walk?
    public var updatedAt: Date

    public init(
        hikeID: UUID,
        title: String,
        tintHex: String,
        totalDistanceMeters: Double,
        polyline: [CodableCoordinate],
        pauseIndices: [Int] = [],
        elevationLowMeters: Double? = nil,
        elevationHighMeters: Double? = nil,
        elevationGainMeters: Double? = nil,
        elevationLossMeters: Double? = nil,
        elevationProfileMeters: [Double]? = nil, // swiftlint:disable:this discouraged_optional_collection
        elevationProfilePauseIndices: [Int]? = nil, // swiftlint:disable:this discouraged_optional_collection
        liveFix: LiveFix? = nil,
        walk: Walk? = nil,
        updatedAt: Date = .now
    ) {
        self.hikeID = hikeID
        self.title = title
        self.tintHex = tintHex
        self.totalDistanceMeters = totalDistanceMeters
        self.elevationLowMeters = elevationLowMeters
        self.elevationHighMeters = elevationHighMeters
        self.elevationGainMeters = elevationGainMeters
        self.elevationLossMeters = elevationLossMeters
        self.elevationProfileMeters = elevationProfileMeters
        self.elevationProfilePauseIndices = elevationProfilePauseIndices
        self.polyline = polyline
        self.pauseIndices = pauseIndices
        self.liveFix = liveFix
        self.walk = walk
        self.updatedAt = updatedAt
        schemaVersion = Self.currentSchemaVersion
    }

    /// The walk in progress along the trail. Coverage rather than position: how
    /// much of the route its matches have spanned, which halfway back along an
    /// out-and-back is not where the hiker is.
    public struct Walk: Codable, Sendable, Equatable {
        /// A `String` raw value, legible on the wire and stable if the cases
        /// are reordered.
        public enum State: String, Codable, Sendable {
            case active = "active"
            case finished = "finished"
            case paused = "paused"
        }

        public var state: State
        public var coveredFraction: Double
        /// In meters along the route.
        public var furthestDistanceMeters: Double
        /// With the pauses taken out.
        public var activeSeconds: TimeInterval
        public var startedAt: Date
        /// The rest of the trail at this walk's own pace, or `nil` when the
        /// app's `WalkTimeLeft` had nothing honest to say.
        public var secondsLeft: TimeInterval?
        /// How far it is from the walk's last match to the end it is going for.
        /// `nil` from an older writer, where
        /// ``SharedTrailSnapshot/remainingDistanceMeters`` falls back to the
        /// stored end.
        public var metersLeft: Double?
        /// What the line still climbs over ``metersLeft``, as the hiker will
        /// meet it. `nil` with no heights there, and from an older writer.
        public var ascentLeftMeters: Double?
        /// Which end ``metersLeft`` is measured to, and so which side of the
        /// hiker is behind them. Nothing else here can say it: halfway along a
        /// route both ends are as far. `nil` before a first match and from an
        /// older writer, and read as the stored end.
        public var direction: RouteTravelDirection?
        /// When the walk last matched the trail, and so how old what it says of
        /// the way ahead is once the payload has no ``LiveFix``: the app goes on
        /// writing one with a hiker off the trail. `nil` from an older writer.
        public var matchedAt: Date?

        public init(
            state: State,
            coveredFraction: Double,
            furthestDistanceMeters: Double,
            activeSeconds: TimeInterval,
            startedAt: Date,
            secondsLeft: TimeInterval? = nil,
            metersLeft: Double? = nil,
            ascentLeftMeters: Double? = nil,
            direction: RouteTravelDirection? = nil,
            matchedAt: Date? = nil
        ) {
            self.state = state
            self.coveredFraction = coveredFraction
            self.furthestDistanceMeters = furthestDistanceMeters
            self.activeSeconds = activeSeconds
            self.startedAt = startedAt
            self.secondsLeft = secondsLeft
            self.metersLeft = metersLeft
            self.ascentLeftMeters = ascentLeftMeters
            self.direction = direction
            self.matchedAt = matchedAt
        }
    }

    public struct LiveFix: Codable, Sendable, Equatable {
        public var coordinate: CodableCoordinate
        public var distanceAlongRouteMeters: Double
        public var offRouteMeters: Double
        /// The *trail's* elevation where the hiker was matched, not the
        /// receiver's altitude, so it agrees with the app's elevation chart.
        public var elevationMeters: Double?
        /// When the fix came. A later write of the payload, for a pause or the end
        /// of a walk, leaves it as it is: the widgets count the position's age from
        /// it (``SharedTrailSnapshot/positionExpiresAt``).
        public var timestamp: Date

        public init(
            coordinate: CodableCoordinate,
            distanceAlongRouteMeters: Double,
            offRouteMeters: Double,
            timestamp: Date,
            elevationMeters: Double? = nil
        ) {
            self.coordinate = coordinate
            self.distanceAlongRouteMeters = distanceAlongRouteMeters
            self.offRouteMeters = offRouteMeters
            self.elevationMeters = elevationMeters
            self.timestamp = timestamp
        }
    }

    /// A stand-in for `CLLocationCoordinate2D`, which is neither `Codable` nor
    /// `Sendable`.
    public struct CodableCoordinate: Codable, Sendable, Equatable {
        public var latitude: Double
        public var longitude: Double

        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    /// Distance from the live fix to the end a walk under way is going for, and
    /// otherwise to the route's stored end. A paused walk needs no fix for it:
    /// what it has left stands until it is resumed.
    public var remainingDistanceMeters: Double? {
        guard liveFix != nil || walk?.state == .paused else { return nil }
        return walk?.metersLeft ?? liveFix.map { fix in
            RouteProgress.remaining(along: fix.distanceAlongRouteMeters, of: totalDistanceMeters)
        }
    }

    /// Fraction of the route completed at the live fix, 0...1.
    public var fractionComplete: Double? {
        guard let liveFix else { return nil }
        return RouteProgress.fraction(along: liveFix.distanceAlongRouteMeters, of: totalDistanceMeters)
    }

    /// The walk's coverage while one is under way, otherwise the live position.
    public var progressFraction: Double? {
        walk?.coveredFraction ?? fractionComplete
    }

    /// The part of the route behind the hiker, or `nil` with no position on it.
    /// Position and not coverage, which says how much was walked and not where.
    /// A follow with no walk reads as going for the stored end.
    public var wayBehind: TrailWayBehind? {
        fractionComplete.map { position in
            TrailWayBehind(position: position, isTowardsStart: walk?.direction == .towardsStart)
        }
    }

}

/// Which of `count` points a line of at most `maxPoints` keeps: a fixed
/// stride that always keeps the first and the last.
///
/// Indices rather than points, so that every caller takes the same ones. Two
/// implementations of the stride would put a point at one place with the
/// height of another.
public func decimatedIndices(count: Int, maxPoints: Int = 180) -> [Int] {
    guard count > maxPoints, maxPoints > 1 else { return Array(0..<max(0, count)) }
    let lastIndex = count - 1
    let step = Double(lastIndex) / Double(maxPoints - 1)
    var result: [Int] = []
    result.reserveCapacity(maxPoints)
    for i in 0..<maxPoints {
        result.append(min(Int((Double(i) * step).rounded()), lastIndex))
    }
    return result
}
