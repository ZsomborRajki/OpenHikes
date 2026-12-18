//
//  SharedTrailSnapshot.swift
//  OpenHikesShared
//
//  The small, precomputed payload the main app writes and the widget reads.
//  Assembled only by the main app process (foreground or a
//  background significant-location-change relaunch) — nothing downstream ever
//  recomputes trail geometry or GPS matching itself.
//

import Foundation

/// Identifies the trail widgets' timeline kinds, shared so each widget's
/// `kind:` and the app's `reloadTimelines(ofKind:)` calls can never drift
/// apart.
///
/// Two widgets draw one entry: *Trail* leads with the map, and *Trail Stats*
/// leads with the figures and keeps the map to a panel. The app writes one
/// payload for both, so whatever asks WidgetKit for a redraw asks for every
/// kind in ``all``.
public enum TrailWidgetKind {
    /// The Trail widget.
    public static let id = "TrailWidget"
    /// The Trail Stats widget.
    public static let statsID = "TrailStatsWidget"
    /// Every kind that draws the trail or the recording payload.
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
    /// Cumulative climb over the whole route, summed between consecutive
    /// points that carry an elevation — not `high - low`, which a rolling
    /// trail understates by every descent it makes on the way up.
    public var elevationGainMeters: Double?
    /// Cumulative descent, the companion to ``elevationGainMeters``.
    public var elevationLossMeters: Double?
    /// The route's heights at even steps of its length, the first at its
    /// start and the last at its end: enough to draw the shape of the climb,
    /// not to measure it. `nil` for a route with no heights, and from a
    /// writer that sent none.
    ///
    /// Sampled by the app, where the route's profile is, for the Trail Stats
    /// widget's large size. The totals above are counted over every height
    /// and are never read off these.
    ///
    /// Optional, and not empty, so that a payload a build wrote before the
    /// field existed still decodes: the widget reads what the last launch
    /// left in the App Group until the app runs again.
    public var elevationProfileMeters: [Double]? // swiftlint:disable:this discouraged_optional_collection
    /// The indices into ``elevationProfileMeters`` of the heights a pause
    /// arrives at, in order: the convention ``pauseIndices`` keeps for the
    /// line. `nil` for a route with no pause, and from a writer that sent
    /// none.
    ///
    /// The step arriving at each one crosses a lift, a drive or the jump
    /// between two GPX `<trkseg>`s. The route counts no climb over it, so
    /// the profile draws no slope there: the heights either side are two
    /// pieces of walking, and each is read from its own piece.
    public var elevationProfilePauseIndices: [Int]? // swiftlint:disable:this discouraged_optional_collection
    /// Decimated route, in order — enough points to draw the trail's shape,
    /// not the full track. See ``line(of:cutAt:maxPoints:pauseEndBudget:coordinate:)``.
    public var polyline: [CodableCoordinate]
    /// The indices into ``polyline`` of the points a pause arrives at, in
    /// order — the convention ``WatchTrailPackage/pauseIndices`` keeps.
    ///
    /// The leg arriving at each one is a drive, a lift or the jump between two
    /// GPX `<trkseg>`s, and is not trail (#962), so the widget draws it faded
    /// and dotted rather than as the line (#1034), cut there by
    /// ``TrailStroke``'s pieces. Only a leg that is the pause alone is named
    /// here: the decimation keeps both ends of a pause it names, and one it
    /// could not afford is not named at all rather than folded into a leg
    /// with walking in it.
    public var pauseIndices: [Int]
    public var liveFix: LiveFix?
    /// The walk under way along this trail, if there is one — see ``Walk``.
    ///
    /// While it is present the percentage in ``statusText`` is
    /// coverage rather than position, and its caption says so.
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

    /// What the app has recorded about the walk in progress along the trail:
    /// how much of it has been covered, whether the hiker has paused, and
    /// how long they have been moving.
    ///
    /// Coverage rather than position, deliberately. ``fractionComplete``
    /// reads where the hiker *is*; this reads how much of the route their
    /// consecutive matches have actually spanned, so a hiker who opened the
    /// app on the return leg of an out-and-back reads 50% here where the
    /// position would say 100%. The app computes it — the widget and the
    /// Live Activity only ever draw it.
    public struct Walk: Codable, Sendable, Equatable {
        /// Whether coverage is still accruing. A `String` raw value for the
        /// reason `HikeActivityAttributes.ContentState.RunState` has one:
        /// legible on the wire, and stable if the cases are reordered.
        public enum State: String, Codable, Sendable {
            case active = "active"
            case finished = "finished"
            case paused = "paused"
        }

        /// Which end of the route a walk is going for. A `String` raw value
        /// for the reason ``State`` has one.
        public enum Direction: String, Codable, Sendable {
            /// The way the route's distances run.
            case towardsEnd = "towardsEnd"
            /// Back towards the route's stored start.
            case towardsStart = "towardsStart"
        }

        public var state: State
        /// Covered length over the route's length, 0...1.
        public var coveredFraction: Double
        /// The furthest point along the route any match reached, in metres.
        public var furthestDistanceMeters: Double
        /// The walk's clock with its pauses taken out.
        public var activeSeconds: TimeInterval
        public var startedAt: Date
        /// How long the rest of the trail takes at this walk's own pace, or
        /// `nil` when the app had nothing honest to say — the app's
        /// `WalkTimeLeft` decides. Computed there because the route's heights
        /// are there; carried here so the Lock Screen says the same figure.
        public var secondsLeft: TimeInterval?
        /// How far the rest of the trail is: from where the walk last matched
        /// to the end it is going for, which is the distance ``secondsLeft``
        /// times. Computed by the app because only the walk's matches know
        /// which end that is, and neither the live fix's position nor the
        /// coverage can say it: a hiker who turned back has the way back
        /// ahead of them. `nil` from a writer that sent none, where
        /// ``SharedTrailSnapshot/remainingDistanceMeters`` falls back to the
        /// position's distance to the stored end, as for a plain follow.
        public var metersLeft: Double?
        /// What the line still climbs between where the walk last matched
        /// and the end it is going for: the climb ``secondsLeft`` times, as
        /// the hiker will meet it, so a walk heading back down a route has
        /// the route's descents ahead of it as its climb. `nil` with no
        /// heights there, and from a writer that sent none.
        public var ascentLeftMeters: Double?
        /// Which end the walk is going for: the end ``metersLeft`` is
        /// measured to, and so which side of the hiker is behind them.
        ///
        /// Carried because nothing else here can say it. Halfway along a
        /// route both ends are as far, so the distance left names neither,
        /// and the coverage keeps how much was walked and not which way.
        /// The widget draws the line behind the hiker apart from the line
        /// ahead, and reads which is which from this.
        ///
        /// `nil` before a first match, and from a writer that sent none,
        /// where the way ahead reads as the route's stored end, as
        /// ``SharedTrailSnapshot/remainingDistanceMeters`` falls back.
        public var direction: Direction?

        public init(
            state: State,
            coveredFraction: Double,
            furthestDistanceMeters: Double,
            activeSeconds: TimeInterval,
            startedAt: Date,
            secondsLeft: TimeInterval? = nil,
            metersLeft: Double? = nil,
            ascentLeftMeters: Double? = nil,
            direction: Direction? = nil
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
        }
    }

    public struct LiveFix: Codable, Sendable, Equatable {
        public var coordinate: CodableCoordinate
        public var distanceAlongRouteMeters: Double
        public var offRouteMeters: Double
        /// The *trail's* elevation where the hiker was matched, not the
        /// altitude their receiver reported. Read off the same profile the
        /// match came from, so the number agrees with the elevation chart in
        /// the app rather than with GPS vertical noise.
        public var elevationMeters: Double?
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

    /// A `Codable`, `Sendable` stand-in for `CLLocationCoordinate2D` (which is
    /// neither), so this package doesn't need to import CoreLocation.
    public struct CodableCoordinate: Codable, Sendable, Equatable {
        public var latitude: Double
        public var longitude: Double

        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    /// Distance remaining to the end of the route from the live fix, if any:
    /// to the end a walk under way is going for — ``Walk/metersLeft`` — and
    /// otherwise to the route's stored end.
    public var remainingDistanceMeters: Double? {
        guard let liveFix else { return nil }
        return walk?.metersLeft ?? RouteProgress.remaining(
            along: liveFix.distanceAlongRouteMeters,
            of: totalDistanceMeters
        )
    }

    /// Fraction of the route completed so far, 0...1, if there's a live fix
    /// and a route length to measure it against (``RouteProgress``).
    public var fractionComplete: Double? {
        guard let liveFix else { return nil }
        return RouteProgress.fraction(along: liveFix.distanceAlongRouteMeters, of: totalDistanceMeters)
    }

    /// The fraction the progress bar should draw: the walk's coverage while
    /// one is under way, otherwise the live position. `nil` when there is
    /// neither — nothing to draw a bar for.
    public var progressFraction: Double? {
        walk?.coveredFraction ?? fractionComplete
    }

    /// The part of the route behind the hiker, or `nil` with no position
    /// on it: what the Trail widget draws apart from the way ahead.
    ///
    /// Position and not coverage, which ``progressFraction`` is. Coverage
    /// says how much was walked and not where, and a line is drawn
    /// somewhere: the ground behind the hiker is the one stretch of it the
    /// payload can place. A follow with no walk has no direction, and reads
    /// as going for the route's stored end, as ``remainingDistanceMeters``
    /// does.
    public var wayBehind: TrailWayBehind? {
        fractionComplete.map { position in
            TrailWayBehind(position: position, isTowardsStart: walk?.direction == .towardsStart)
        }
    }

}

/// Which of `count` points a line of at most `maxPoints` keeps: a fixed
/// stride that always keeps the first and the last, so the drawn shape's
/// endpoints match the real route. A widget is only ever a few hundred pixels
/// wide, so a simple stride is enough — no need for Douglas-Peucker.
///
/// Indices rather than points, so every caller takes the same points however
/// much it needs from each — the watch's trail package wants the elevation
/// there too — rather than reimplementing the stride. Two implementations of
/// one stride is two roundings that have to agree, and the cost of their
/// disagreeing is a point drawn at one place and labelled with the height of
/// another.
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
