//
//  WatchRouteTracker.swift
//  OpenHikesShared
//
//  Where along a trail somebody is standing, worked out on the watch, which has
//  a receiver and the trail's line of its own and may be out of the phone's
//  range.
//
//  It is one polyline and one question about it, not `TrailMatcher`, and must
//  not grow toward it: a watch that disagreed with the phone about which trail
//  a hiker is on would be worse than one that speaks only of the trail it was
//  sent.
//
//  On a trail that comes back along itself, both legs are as near the hiker,
//  and as near the last match too, because an out-and-back is symmetric about
//  its turn. So among legs tied on distance the hiker's course chooses first,
//  then the last match, then the order of the line.
//  ``tieBreakBar(closestOffRouteMeters:)`` says which legs are tied, and
//  ``keepsWindowReading(windowClosestOffRouteMeters:routeClosestOffRouteMeters:)``
//  when a leg far along the line may win.
//
//  A fix with no course and no last match is a guess between those legs, so it
//  is shown and never kept: kept, it would hold a hiker on the way home to the
//  way out.
//

import Foundation

public struct WatchRouteTracker: Sendable, Equatable {
    /// How far off the line a fix may be and still count as on the trail:
    /// `RouteProfile.followMatchThresholdMeters`, so a phone and a watch on one
    /// walk agree about it.
    public static let matchThresholdMeters: Double = 75

    /// How far along the line, either side of the last match, a fix is looked
    /// for before the whole trail is.
    /// `RouteProfile.continuitySearchRadiusMeters`: far more than a hiker walks
    /// between fixes, to take in a run of rejected fixes or a screen that was
    /// asleep.
    public static let continuityWindowMeters: Double = 1000

    /// How much further from the line than the closest leg another may be and
    /// still tie with it: `RouteProfile.tieBreakToleranceMeters`. Wide enough
    /// for two legs of an out-and-back sampled a few meters apart, too narrow
    /// for ground that is really different.
    public static let tieBreakToleranceMeters: Double = 20

    /// How far from the line a leg may be and still tie with the closest one,
    /// `closest` meters off.
    ///
    /// While the closest is on the trail the bar stops at
    /// ``matchThresholdMeters``, so a leg on the trail is never traded for one
    /// off it. Beside a straight line, a fix 69 m from one leg is 83 m from the
    /// end of the leg before, which would otherwise win and tell the hiker they
    /// had left the trail.
    ///
    /// It never rises as the closest falls, so a scan can drop whatever the
    /// best so far puts past it.
    /// `RouteProfile.tieBreakBar(closestOffRouteMeters:matchRadius:)` is the
    /// same rule, which this package cannot import, and
    /// `WatchFixPolicyParityTests` holds the two together.
    public static func tieBreakBar(closestOffRouteMeters closest: Double) -> Double {
        let bar = closest + tieBreakToleranceMeters
        guard closest <= matchThresholdMeters else { return bar }
        return min(bar, matchThresholdMeters)
    }

    /// Whether a fix with nothing on the trail inside the window is still read
    /// there, its closest leg `windowClosest` meters off, when a leg outside it
    /// is on the trail, `routeClosest` meters off: only while the two are tied.
    ///
    /// Without it the capped bar leaves the far leg alone to choose. A hiker
    /// who steps 76 m off the way out, where the way back runs 5 m nearer,
    /// would be moved to the way back, kilometers along, and the window with
    /// them for good.
    ///
    /// `RouteProfile.keepsWindowReading(windowClosestOffRouteMeters:routeClosestOffRouteMeters:)`
    /// is the same rule, held to this one by `WatchFixPolicyParityTests`.
    public static func keepsWindowReading(
        windowClosestOffRouteMeters windowClosest: Double,
        routeClosestOffRouteMeters routeClosest: Double
    ) -> Bool {
        routeClosest <= matchThresholdMeters
            && windowClosest <= routeClosest + tieBreakToleranceMeters
    }

    /// How far a leg's direction may differ from the hiker's course and still
    /// be the way they are going: `RouteProfile.courseAgreementDegrees`. The
    /// two legs of an out-and-back are 180° apart, so 90° leaves room for noise
    /// in either.
    public static let courseAgreementDegrees: Double = 90

    /// How close two legs' distances from the last match must be for it to have
    /// nothing to say.
    ///
    /// At the turn of an out-and-back the two are equal but for rounding, and a
    /// plain `<` would read one fix as 25% or 75% of the way by its last bit.
    /// Below this the line's order decides, which under-reports progress rather
    /// than say a hiker is nearly home.
    public static let continuityTieMeters: Double = 1

    /// What one fix resolved to.
    public struct Position: Equatable, Sendable {
        /// On the trail's own scale, as ``remainingMeters`` is.
        public var distanceAlongRouteMeters: Double
        public var remainingMeters: Double
        public var fractionComplete: Double
        /// How far the fix fell from the line, on the trail or not: a hiker who
        /// has left it is better served by "180 m" than by a screen that stops
        /// saying anything.
        public var offRouteMeters: Double
        /// The trail's height where the fix was matched, not the receiver's, as
        /// in `SharedTrailSnapshot.LiveFix`: GPS vertical noise is not a
        /// trail's elevation.
        public var trailElevationMeters: Double?
        public var isOnTrail: Bool
    }

    private let points: [WatchTrailPoint]
    /// Cumulative meters along the line, aligned with `points`. A paused leg
    /// adds nothing: it is a drive or a lift, and counted it would squeeze
    /// every reading after it.
    private let lineDistances: [Double]
    /// The legs a pause opened, by the index of the point they leave, which are
    /// never matched: ``WatchTrailPackage/pausedLegs``, the same legs the map
    /// draws dotted.
    private let pausedSegments: Set<Int>
    /// Trail meters per line meter. The line the watch was sent has fewer
    /// points than the trail, so it is shorter, and a hiker must not be told
    /// the trail is.
    private let scale: Double
    private let totalDistanceMeters: Double
    /// Where the last accepted match landed, in line meters. `nil` until there
    /// is one and after ``forgetPosition()``, when the whole line is searched.
    private var anchorLineDistance: Double?
    /// The anchor ``forgetPosition()`` let go of. Only a tie-break, never a
    /// window to search, since the hiker may have walked on. Where a loop
    /// starts and ends it is what keeps a hiker who has just finished from
    /// reading as about to start.
    private var forgottenAnchorLineDistance: Double?

    public init(_ package: WatchTrailPackage) {
        points = package.points
        let paused = Set(package.pausedLegs)
        pausedSegments = paused
        var cumulative: [Double] = []
        cumulative.reserveCapacity(package.points.count)
        var running = 0.0
        var previous: WatchTrailPoint?
        for (index, point) in package.points.enumerated() {
            if let previous, !paused.contains(index - 1) {
                let leg = Geodesy.distanceMeters(
                    fromLatitude: previous.latitude,
                    longitude: previous.longitude,
                    toLatitude: point.latitude,
                    longitude: point.longitude
                )
                // A point that is not a number would make the whole trail's
                // length one.
                running += leg.isFinite ? leg : 0
            }
            cumulative.append(running)
            previous = point
        }
        lineDistances = cumulative
        // A package that claims no length must not turn every reading below
        // into zero, so it takes the line's own.
        totalDistanceMeters = package.totalDistanceMeters > 0
            ? package.totalDistanceMeters
            : running
        scale = running > 0 && package.totalDistanceMeters > 0
            ? package.totalDistanceMeters / running
            : 1
    }

    /// What a fix at a coordinate reads on the trail's scale when matched to
    /// the leg that leaves point `leg`, by the projection
    /// ``advance(latitude:longitude:courseDegrees:)`` makes, so that a junction
    /// the phone places on the line compares with a fix directly. `nil` for a
    /// leg the line does not have.
    public func trailDistance(latitude: Double, longitude: Double, onLeg leg: Int) -> Double? {
        guard leg >= 0, leg + 1 < points.count else { return nil }
        let start = points[leg]
        let end = points[leg + 1]
        let projection = Geodesy.project(
            latitude: latitude,
            longitude: longitude,
            onSegmentFromLatitude: start.latitude,
            longitude: start.longitude,
            toLatitude: end.latitude,
            longitude: end.longitude
        )
        let along = lineDistances[leg] + (lineDistances[leg + 1] - lineDistances[leg]) * projection.fraction
        return min(max(along * scale, 0), totalDistanceMeters)
    }

    public var isUsable: Bool { points.count > 1 }

    /// Forgets where the hiker was, so the next fix is looked for along the
    /// whole trail, for a feed back after a gap: the ground between was
    /// unobserved, and can be longer than the continuity window.
    /// ``WatchFollowClaim`` names the gaps.
    public mutating func forgetPosition() {
        if let anchorLineDistance { forgottenAnchorLineDistance = anchorLineDistance }
        anchorLineDistance = nil
    }

    /// Matches a fix, or answers `nil` with no line to match against.
    ///
    /// - Parameter courseDegrees: the way the hiker is going, clockwise from
    ///   north, or `nil` when the receiver cannot say. `CLLocation.course` is
    ///   negative then, as it is for a hiker standing still, and passed through
    ///   it would read as a bearing.
    public mutating func advance(
        latitude: Double,
        longitude: Double,
        courseDegrees: Double? = nil
    ) -> Position? {
        guard let match = nearest(
            latitude: latitude,
            longitude: longitude,
            courseDegrees: courseDegrees
        ) else { return nil }
        let isOnTrail = match.offRouteMeters <= Self.matchThresholdMeters
        // A guess between legs is not kept: see this file's header.
        if isOnTrail, anchorLineDistance != nil || Self.isCourse(courseDegrees) {
            anchorLineDistance = match.lineDistance
        }
        let alongTrail = min(max(match.lineDistance * scale, 0), totalDistanceMeters)
        return Position(
            distanceAlongRouteMeters: alongTrail,
            remainingMeters: RouteProgress.remaining(along: alongTrail, of: totalDistanceMeters),
            fractionComplete: RouteProgress.fraction(along: alongTrail, of: totalDistanceMeters) ?? 0,
            offRouteMeters: match.offRouteMeters,
            trailElevationMeters: match.elevationMeters,
            isOnTrail: isOnTrail
        )
    }

    private struct Candidate {
        var lineDistance: Double
        var offRouteMeters: Double
        var elevationMeters: Double?
        /// Whether this leg runs the way the hiker is going. `false` with no
        /// course to compare with.
        var runsWithTheHiker: Bool
    }

    /// The closest point on the line, looked for in the continuity window
    /// first. A plain scan: it is a few hundred legs, about once a second.
    private func nearest(
        latitude: Double,
        longitude: Double,
        courseDegrees: Double?
    ) -> Candidate? {
        let windowed = anchorLineDistance.flatMap { anchor in
            scan(
                latitude: latitude,
                longitude: longitude,
                courseDegrees: courseDegrees,
                within: (anchor - Self.continuityWindowMeters)...(anchor + Self.continuityWindowMeters)
            )
        }
        if let windowed, windowed.winner.offRouteMeters <= Self.matchThresholdMeters {
            return windowed.winner
        }
        let whole = scan(
            latitude: latitude,
            longitude: longitude,
            courseDegrees: courseDegrees,
            within: nil
        )
        if let windowed, let whole, Self.keepsWindowReading(
            windowClosestOffRouteMeters: windowed.closestOffRouteMeters,
            routeClosestOffRouteMeters: whole.closestOffRouteMeters
        ) {
            return windowed.winner
        }
        return whole?.winner
    }

    /// The leg a scan chose, and how far off the closest leg it met was.
    private struct Scan {
        var winner: Candidate
        var closestOffRouteMeters: Double
    }

    private func scan(
        latitude: Double,
        longitude: Double,
        courseDegrees: Double?,
        within window: ClosedRange<Double>?
    ) -> Scan? {
        guard points.count > 1 else { return nil }
        var closest = Double.infinity
        var contenders: [Candidate] = []
        for index in 0..<(points.count - 1) where !pausedSegments.contains(index) {
            if let window,
               lineDistances[index + 1] < window.lowerBound
                   || lineDistances[index] > window.upperBound { continue }
            let start = points[index]
            let end = points[index + 1]
            let projection = Geodesy.project(
                latitude: latitude,
                longitude: longitude,
                onSegmentFromLatitude: start.latitude,
                longitude: start.longitude,
                toLatitude: end.latitude,
                longitude: end.longitude
            )
            // Past the bar the best so far sets, a leg can never tie: the final
            // bar is no higher.
            guard projection.offRouteMeters <= Self.tieBreakBar(closestOffRouteMeters: closest) else { continue }
            closest = min(closest, projection.offRouteMeters)
            let segmentLength = lineDistances[index + 1] - lineDistances[index]
            contenders.append(
                Candidate(
                    lineDistance: lineDistances[index] + segmentLength * projection.fraction,
                    offRouteMeters: projection.offRouteMeters,
                    elevationMeters: elevation(from: start, to: end, fraction: projection.fraction),
                    runsWithTheHiker: runsWithTheHiker(projection, courseDegrees: courseDegrees)
                )
            )
        }
        // The early contenders were kept against a weaker bar than the final
        // one.
        let bar = Self.tieBreakBar(closestOffRouteMeters: closest)
        contenders.removeAll { $0.offRouteMeters > bar }
        return preferred(among: contenders).map { Scan(winner: $0, closestOffRouteMeters: closest) }
    }

    /// The winner among legs that tie on distance: the hiker's course, then the
    /// last match or the one ``forgetPosition()`` let go of, then the line's
    /// order.
    private func preferred(among contenders: [Candidate]) -> Candidate? {
        guard contenders.count > 1 else { return contenders.first }
        let agreeing = contenders.filter(\.runsWithTheHiker)
        let shortlist = agreeing.isEmpty ? contenders : agreeing
        guard let anchor = anchorLineDistance ?? forgottenAnchorLineDistance else { return shortlist.first }
        return shortlist.min { lhs, rhs in
            let left = abs(lhs.lineDistance - anchor)
            let right = abs(rhs.lineDistance - anchor)
            // `min(by:)` keeps the earlier one when this says no.
            guard abs(left - right) > Self.continuityTieMeters else { return false }
            return left < right
        }
    }

    /// Whether a leg runs the way the hiker is going. One lying square across
    /// it, as the few meters that join an out-and-back's legs do, does not;
    /// `RouteProfile` reads that boundary the same way.
    private func runsWithTheHiker(
        _ projection: Geodesy.SegmentProjection,
        courseDegrees: Double?
    ) -> Bool {
        guard Self.isCourse(courseDegrees), let courseDegrees,
              projection.dx != 0 || projection.dy != 0 else { return false }
        return Geodesy.bearingDifference(projection.bearingDegrees, courseDegrees) < Self.courseAgreementDegrees
    }

    private static func isCourse(_ degrees: Double?) -> Bool {
        guard let degrees else { return false }
        return degrees.isFinite && degrees >= 0
    }

    /// The trail's height part-way along a leg, or the one end's that has any:
    /// an imported GPX file is often missing some.
    private func elevation(
        from start: WatchTrailPoint,
        to end: WatchTrailPoint,
        fraction: Double
    ) -> Double? {
        switch (start.elevationMeters, end.elevationMeters) {
        case let (low?, high?): low + (high - low) * fraction
        case let (low?, nil): low
        case let (nil, high?): high
        case (nil, nil): nil
        }
    }
}
