//
//  TrailWalk.swift
//  OpenHikesData
//
//  The value types behind a walk along a followed trail: the ground it
//  covered, the numbers that decide when it is over, and the record of one
//  still under way. The live state is the app's `TrailWalkSession`.
//

import Algorithms
import Foundation
import OpenHikesShared

/// The numbers a walk is decided by: proposals the walk suites pin, not
/// measurements.
nonisolated public enum TrailWalkPolicy {
    /// Two consecutive matches further apart than this along the route are not
    /// bridged: a lost signal must not paint the valley in between as walked.
    /// The order of a background significant-change step.
    public static let gapBoundMeters: Double = 500
    /// A walk that covered less than this is not kept.
    public static let minimumCoverageMeters: Double = 100
    /// How long a stretch back has to be to count as a turn: shorter, it is a
    /// match that landed behind the one before it. The slack a match is allowed
    /// off the route, read along it.
    public static let minimumTurnMeters: Double = RouteProfile.followMatchThresholdMeters
    /// Coverage at or above this, with a match this close to *either* end of
    /// the route, is the walk reaching the end on its own. Either end, because
    /// a track is stored in its importer's direction, not the hiker's.
    public static let reachedEndFraction: Double = 0.95
    public static let reachedEndProximityMeters: Double = 50
    /// No on-route match for this long ends a *following* walk as abandoned. A
    /// paused walk's last match stands still however long the hiker means to
    /// rest: ``staleAtLaunchAfter`` is its backstop.
    public static let abandonAfter: TimeInterval = 6 * 3600
    /// A walk found open at launch with no activity for this long is closed as
    /// abandoned before anything adopts it.
    public static let staleAtLaunchAfter: TimeInterval = 24 * 3600
    /// How often the walk in progress is written while it accrues: never per
    /// fix.
    public static let persistInterval: TimeInterval = 45

    public static func hasReachedEnd(coveredFraction: Double, distanceToNearestEndMeters: Double) -> Bool {
        coveredFraction >= reachedEndFraction && distanceToNearestEndMeters <= reachedEndProximityMeters
    }
}

/// Why a walk ended. Stored by raw value, so that one a later build adds
/// degrades here instead of failing to decode.
nonisolated public enum TrailWalkEndReason: String, Codable, Hashable, Sendable {
    /// No on-route match for ``TrailWalkPolicy/abandonAfter``, or a walk
    /// found open at launch and older than ``TrailWalkPolicy/staleAtLaunchAfter``.
    case abandoned = "abandoned"
    case ended = "ended"
    case reachedEnd = "reachedEnd"
    /// The walk *was* the recording: see ``HikeWalk/recorded(_:prepared:)``.
    /// Not ``ended``, because the history has to tell it from a later follow
    /// along the saved hike.
    case recorded = "recorded"
    /// The hike's route was edited under the walk, here or on another device.
    /// Ended rather than carried over: its distances mean nothing on another
    /// line. See ``TrailWalkRecord/routeRevision``.
    case routeChanged = "routeChanged"
}

/// Whether a walk is accruing coverage or deliberately not.
nonisolated public enum TrailWalkPhase: String, Codable, Hashable, Sendable {
    case following = "following"
    case paused = "paused"
}

/// The union of along-route intervals a walk's matches have spanned, which
/// way each was walked, and which way the walk is going now.
///
/// Coverage, not position: walking a section twice adds nothing, and skipping
/// one subtracts it. Each way is a union of its own, because the climb
/// depends on it and nothing else can say it afterwards.
nonisolated public struct TrailWalkCoverage: Codable, Equatable, Sendable {
    /// Flat pairs in meters along the route, each written the way it was
    /// walked, so a pair that runs downwards was walked towards the route's
    /// stored start. The pairs walked each way are merged and sorted by start
    /// among themselves, the ones towards the end first. The sidecar and the
    /// mirrored row store this shape.
    public private(set) var intervals: [Double] = []
    public private(set) var furthestDistanceMeters: Double = 0
    /// Where the last on-route match landed: `nil` before the first, and after
    /// a break in continuity.
    public private(set) var lastMatchedDistance: Double?
    /// ``RouteTravelDirection`` by raw value.
    private var directionID: String?
    /// How far the matches have got the way the walk is going, which a turn is
    /// measured from; before it has a way, where they began. `nil` before the
    /// first match, and after a break in continuity.
    private var furthestThisWayMeters: Double?
    /// The horizontal accuracy of the fix behind ``furthestThisWayMeters``, in
    /// meters. `nil` too on a record written before this was kept.
    private var furthestThisWayAccuracyMeters: Double?

    public init() {
        // The memberwise initializer is private, since the union is.
    }

    /// The flat storage read as `(start, end)` pairs, dropping a trailing
    /// element with no partner rather than trapping on it. Lazy, because
    /// ``insert(from:to:)`` runs on every match.
    private static func pairs(
        of intervals: [Double]
    ) -> some Sequence<(start: Double, end: Double)> {
        intervals.chunks(ofCount: 2).lazy.compactMap { chunk -> (start: Double, end: Double)? in
            guard chunk.count == 2, let start = chunk.first, let end = chunk.last else { return nil }
            return (start: start, end: end)
        }
    }

    /// The stored stretches walked one way, towards the route's stored start
    /// when `back`, as ranges along the route.
    private static func stretches(
        of intervals: [Double],
        back: Bool
    ) -> some Sequence<ClosedRange<Double>> {
        pairs(of: intervals).lazy.compactMap { pair -> ClosedRange<Double>? in
            guard (pair.end < pair.start) == back else { return nil }
            return min(pair.start, pair.end)...max(pair.start, pair.end)
        }
    }

    private static func pair(_ stretch: ClosedRange<Double>, back: Bool) -> [Double] {
        back ? [stretch.upperBound, stretch.lowerBound] : [stretch.lowerBound, stretch.upperBound]
    }

    /// The same union, from stored pairs, merged again so that a row edited by
    /// hand still reads as one.
    public init(intervals: [Double], furthestDistanceMeters: Double) {
        var built = Self()
        for (start, end) in Self.pairs(of: intervals) {
            built.insert(from: start, to: end)
        }
        // A row whose furthest point was never written still reached the end of
        // its last pair.
        built.furthestDistanceMeters = max(furthestDistanceMeters, built.intervals.max() ?? 0)
        self = built
    }

    /// Folds in an on-route match at `distance` meters along the route, of a
    /// fix good to `accuracy` meters; 0 for a match with no fix behind it.
    public mutating func record(distance: Double, accuracy: Double = 0) {
        furthestDistanceMeters = max(furthestDistanceMeters, distance)
        updateDirection(at: distance, accuracy: accuracy)
        defer { lastMatchedDistance = distance }
        guard let last = lastMatchedDistance,
              last != distance,
              abs(distance - last) <= TrailWalkPolicy.gapBoundMeters
        else { return }
        insert(from: last, to: distance)
    }

    /// Drops the continuity reference, so the next match starts a fresh
    /// interval.
    ///
    /// For a pause and for a confirmed off-route fix, where something says the
    /// hiker did *not* walk the stretch in between, as a lost signal does not.
    /// The way the walk was going stands.
    public mutating func breakContinuity() {
        lastMatchedDistance = nil
        furthestThisWayMeters = nil
        furthestThisWayAccuracyMeters = nil
    }

    /// Which way the walk is going now. `nil` until its matches have moved a
    /// turn's length.
    ///
    /// A turn is measured from the furthest the walk has got the way it is
    /// going, so a match behind the one before it changes nothing. It is at
    /// least ``TrailWalkPolicy/minimumTurnMeters``, and at least the two fixes'
    /// accuracies added up, or matches wandering at a standstill turn the walk
    /// on every swing. A step past ``TrailWalkPolicy/gapBoundMeters`` always
    /// counts, because every step of a significant-change feed can be that
    /// long.
    public var direction: RouteTravelDirection? {
        directionID.flatMap(RouteTravelDirection.init(rawValue:))
    }

    /// Moves ``direction`` on for a match at `distance`, of a fix good to
    /// `accuracy`. A match where the walk already is takes over what a turn is
    /// weighed against, which is how the fix that confirms a proposed walk
    /// hands the walk its accuracy.
    private mutating func updateDirection(at distance: Double, accuracy: Double) {
        guard let reached = furthestThisWayMeters else {
            furthestThisWayMeters = distance
            furthestThisWayAccuracyMeters = accuracy
            return
        }
        let step = distance - reached
        let way: RouteTravelDirection = step == 0 ? direction ?? .towardsEnd : step < 0 ? .towardsStart : .towardsEnd
        let turn = Self.turnMeters(between: furthestThisWayAccuracyMeters ?? 0, and: accuracy)
        guard way == direction || abs(step) >= turn else { return }
        directionID = way.rawValue
        furthestThisWayMeters = distance
        furthestThisWayAccuracyMeters = accuracy
    }

    /// How far apart two matches have to be to turn the walk: see
    /// ``direction``.
    private static func turnMeters(between reachedAccuracy: Double, and accuracy: Double) -> Double {
        (reachedAccuracy + accuracy).clamped(to: TrailWalkPolicy.minimumTurnMeters...TrailWalkPolicy.gapBoundMeters)
    }

    /// The union's total length.
    public var coveredMeters: Double {
        ranges.reduce(0) { total, range in total + (range.upperBound - range.lowerBound) }
    }

    /// The ground covered, whichever way, as one union sorted by start.
    public var ranges: [ClosedRange<Double>] {
        let towardsStart = Array(Self.stretches(of: intervals, back: true))
        let towardsEnd = Array(Self.stretches(of: intervals, back: false))
        guard !towardsStart.isEmpty else { return towardsEnd }
        var union: [ClosedRange<Double>] = []
        for stretch in (towardsEnd + towardsStart).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = union.last, stretch.lowerBound <= last.upperBound {
                union[union.count - 1] = last.lowerBound...max(last.upperBound, stretch.upperBound)
            } else {
                union.append(stretch)
            }
        }
        return union
    }

    /// The stretches walked the way the route's distances run, less a step too
    /// short to be a turn: see ``walkedTowardsStart``.
    public var walkedTowardsEnd: [ClosedRange<Double>] {
        Self.turns(
            Array(Self.stretches(of: intervals, back: false)),
            against: Array(Self.stretches(of: intervals, back: true))
        )
    }

    /// The stretches walked back towards the route's stored start. One walked
    /// there and back is in both.
    ///
    /// Less a step too short to be a turn: matches are not smoothed, and one
    /// that landed behind the last would put a descent on the card of a walk
    /// straight up a hill. ``ranges`` still counts its ground.
    public var walkedTowardsStart: [ClosedRange<Double>] {
        Self.turns(
            Array(Self.stretches(of: intervals, back: true)),
            against: Array(Self.stretches(of: intervals, back: false))
        )
    }

    /// `stretches` less each one too short to be a turn and lying inside one of
    /// `other`'s long enough to be one, so a short there and back keeps both
    /// ways.
    private static func turns(
        _ stretches: [ClosedRange<Double>],
        against other: [ClosedRange<Double>]
    ) -> [ClosedRange<Double>] {
        let minimum = TrailWalkPolicy.minimumTurnMeters
        return stretches.filter { stretch in
            stretch.upperBound - stretch.lowerBound >= minimum || !other.contains { outer in
                outer.upperBound - outer.lowerBound >= minimum
                    && outer.lowerBound <= stretch.lowerBound
                    && stretch.upperBound <= outer.upperBound
            }
        }
    }

    /// The length walked, where a stretch walked there and back counts twice.
    /// The length `RouteProfile.climb(walking:)` climbs, and so what a pace or
    /// a gradient measured against that climb divides by.
    public var walkedMeters: Double {
        (walkedTowardsEnd + walkedTowardsStart).reduce(0) { total, stretch in
            total + (stretch.upperBound - stretch.lowerBound)
        }
    }

    /// Covered length over the route's, clamped to 0…1. `nil` for a route with
    /// no length.
    public func fractionComplete(routeDistanceMeters: Double) -> Double? {
        RouteProgress.fraction(along: coveredMeters, of: routeDistanceMeters)
    }

    public var meetsMinimum: Bool {
        coveredMeters >= TrailWalkPolicy.minimumCoverageMeters
    }

    /// Adds the stretch walked from `start` to `end` to the union of those
    /// walked its way.
    private mutating func insert(from start: Double, to end: Double) {
        let walksBack = end < start
        var mergedStart = min(start, end)
        var mergedEnd = max(start, end)
        var kept: [Double] = []
        kept.reserveCapacity(intervals.count + 2)
        // Towards the end first, then back, whatever order they were walked in:
        // the same ground walked the same ways stores the same bytes.
        for back in [false, true] {
            var placed = back != walksBack
            for stretch in Self.stretches(of: intervals, back: back) {
                if back != walksBack || stretch.upperBound < mergedStart {
                    kept.append(contentsOf: Self.pair(stretch, back: back))
                } else if stretch.lowerBound > mergedEnd {
                    if !placed {
                        kept.append(contentsOf: Self.pair(mergedStart...mergedEnd, back: back))
                        placed = true
                    }
                    kept.append(contentsOf: Self.pair(stretch, back: back))
                } else {
                    mergedStart = min(mergedStart, stretch.lowerBound)
                    mergedEnd = max(mergedEnd, stretch.upperBound)
                }
            }
            if !placed { kept.append(contentsOf: Self.pair(mergedStart...mergedEnd, back: back)) }
        }
        intervals = kept
    }
}

/// A walk still under way, as the sidecar stores it between milestones.
/// Device-local: a second device has no business showing it. Ending a walk
/// moves it into a `HikeWalk` row and clears this in one save.
nonisolated public struct TrailWalkRecord: Codable, Equatable, Sendable {
    public var hikeID: UUID
    public var startedAt: Date
    public var coverage: TrailWalkCoverage
    /// Active time accrued before ``phaseChangedAt``; ``activeSeconds(at:)``
    /// adds the current stretch.
    public var bankedActiveSeconds: TimeInterval
    /// ``TrailWalkPhase`` by raw value.
    public var phaseID: String
    public var phaseChangedAt: Date
    /// When the last on-route match landed, or was seen while paused.
    public var lastMatchedAt: Date?
    /// Where along the route the last *walked* match was: the position, not the
    /// furthest point.
    ///
    /// Not written while paused, or the anchor a pause is measured against
    /// would follow the hiker. `nil` before the first match.
    /// ``TrailWalkCoverage/furthestDistanceMeters`` is then the fallback, not
    /// an equivalent.
    public var lastFollowedDistanceMeters: Double?
    /// The route's length *at the time of the walk*: a later edit must not
    /// rewrite history.
    public var routeDistanceMeters: Double
    /// Which line the walk is along: ``routeRevision(of:)`` when it began.
    /// ``routeDistanceMeters`` alone cannot say, because an edit can move every
    /// meter and leave the length. `nil` on a record written before this
    /// existed, until ``stamped(along:)``.
    public var routeRevision: String?
    /// When the hiker was warned that this walk ends after dark, which they are
    /// once a walk. `nil` too on a record written before this was kept.
    public var warnedOfDarkAt: Date?
    /// A pause made because the hike went missing ends on adoption. A pause
    /// made by the hiker waits for Resume.
    public var setAsideAt: Date?

    public init(hikeID: UUID, routeDistanceMeters: Double, startedAt: Date, routeRevision: String? = nil) {
        self.hikeID = hikeID
        self.routeDistanceMeters = routeDistanceMeters
        self.startedAt = startedAt
        self.routeRevision = routeRevision
        coverage = TrailWalkCoverage()
        bankedActiveSeconds = 0
        phaseID = TrailWalkPhase.following.rawValue
        phaseChangedAt = startedAt
        lastMatchedAt = startedAt
    }

    public var phase: TrailWalkPhase {
        get { TrailWalkPhase(rawValue: phaseID) ?? .following }
        set { phaseID = newValue.rawValue }
    }

    public func activeSeconds(at now: Date) -> TimeInterval {
        guard phase == .following else { return bankedActiveSeconds }
        return bankedActiveSeconds + max(0, now.timeIntervalSince(phaseChangedAt))
    }

    /// When the walk was last known to be on the route.
    public var lastActivityAt: Date { lastMatchedAt ?? startedAt }

    public mutating func pause(at now: Date) {
        guard phase == .following else { return }
        bankedActiveSeconds = activeSeconds(at: now)
        phase = .paused
        phaseChangedAt = now
        // Whatever is walked while paused is not this walk's.
        coverage.breakContinuity()
    }

    public mutating func resume(at now: Date) {
        guard phase == .paused else { return }
        phase = .following
        phaseChangedAt = now
    }

    public var coveredFraction: Double {
        coverage.fractionComplete(routeDistanceMeters: routeDistanceMeters) ?? 0
    }

    /// Whether a match `distance` meters along the route is the walk reaching
    /// whichever end is nearer.
    public func reachesEnd(atMatch distance: Double) -> Bool {
        TrailWalkPolicy.hasReachedEnd(
            coveredFraction: coveredFraction,
            distanceToNearestEndMeters: max(0, min(distance, routeDistanceMeters - distance))
        )
    }

    /// Whether the walk has gone unmatched for long enough to count as
    /// abandoned. A paused walk never is: see ``TrailWalkPolicy/abandonAfter``.
    public func isAbandoned(at now: Date) -> Bool {
        guard phase == .following else { return false }
        return now.timeIntervalSince(lastActivityAt) > TrailWalkPolicy.abandonAfter
    }

    public func isStale(at now: Date) -> Bool {
        now.timeIntervalSince(lastActivityAt) > TrailWalkPolicy.staleAtLaunchAfter
    }

    /// Whether `route` is still the line this walk is along. A record with no
    /// revision says yes: there is nothing to tell an edit from.
    public func isAlong(_ route: [RouteCoordinate]) -> Bool {
        guard routeRevision != nil else { return true }
        return isAlong(revision: Self.routeRevision(of: route))
    }

    /// The same, of a line whose revision is worked out already.
    public func isAlong(revision: String) -> Bool {
        guard let routeRevision else { return true }
        return routeRevision == revision
    }

    /// This record, taken to be along `route` if it names no line.
    public func stamped(along route: [RouteCoordinate]) -> Self {
        guard routeRevision == nil else { return self }
        var stamped = self
        stamped.routeRevision = Self.routeRevision(of: route)
        return stamped
    }

    /// A stable hash of everything that places a distance along `route`, and
    /// nothing else: its coordinates, and where its pauses fall, because the
    /// leg a pause opens is no distance (``RouteCoordinate/legMeters(from:)``).
    /// A height filled in must not end a walk.
    ///
    /// A pause's raw value follows its point's position, and a point without
    /// one adds nothing, so walks already stamped along a line with no pause
    /// still are. The first point has no arriving leg to close.
    public static func routeRevision(of route: [RouteCoordinate]) -> String {
        var hasher = StableHasher()
        for (index, point) in route.enumerated() {
            hasher.combine(point.latitude)
            hasher.combine(point.longitude)
            if index > 0, let boundary = point.boundary { hasher.combine(boundary.rawValue) }
        }
        return String(hasher.value, radix: 16)
    }
}
