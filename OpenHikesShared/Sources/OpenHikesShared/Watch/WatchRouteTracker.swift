//
//  WatchRouteTracker.swift
//  OpenHikesShared
//
//  Where along a trail somebody is standing, worked out on the watch.
//
//  ## Why the watch matches for itself
//
//  Because the phone is in a pocket under a waterproof and may be out of
//  Bluetooth range, and a follow that stopped whenever the link did would be a
//  follow that stopped on exactly the walks this exists for. The watch has its
//  own receiver and, once ``WatchTrailPackage`` has crossed, its own line; it
//  needs nothing further from the phone to answer where on that line a fix
//  fell.
//
//  ## What this is not
//
//  It is not `TrailMatcher`, and the difference is the *graph*. The phone
//  matches a fix against every way in the area, routes between matches through
//  a corridor, and reasons about which trail somebody turned onto — work that
//  needs Overpass, an edge index and a recording's history. This has one
//  polyline and one question about it. Nothing here should grow toward the
//  other: a watch that disagreed with the phone about which trail a hiker is
//  on would be worse than a watch that only ever spoke about the one it was
//  handed.
//
//  ## The out-and-back, which is the case that bites
//
//  A plain nearest-point scan is wrong on a route that comes back along
//  itself: the two legs are the same ground, so a fix on the return leg sits
//  exactly as near the outbound one, and the reported distance-along flips
//  between them fix by fix. Continuity alone does not settle it either, and
//  that is worth saying plainly because it is the obvious fix and it does not
//  work: an out-and-back is *symmetric about its turn*, so the two candidates
//  are equidistant from the last match as well as from the hiker.
//
//  What settles it is the hiker's own direction, which `CLLocation.course`
//  reports on a watch as well as on a phone. Among the candidates that are
//  tied on distance from the line, prefer the ones running *with* the hiker,
//  and among those the one nearest the last match. A fix with no course to
//  offer — a stationary receiver reports −1 — falls back to continuity, and
//  then to the first candidate, which is the reading a hiker who has just
//  opened the app should get.
//
//  A tie never reaches off the trail from a leg on it (#1971). Beside a
//  straight line, a fix 69 m from one leg is 83 m from the end of the leg
//  before, inside the tolerance, and that end is the one the scan meets
//  first and the one nearer a hiker who set off from the start: chosen, it
//  told somebody walking beside the trail they had left it. So while the
//  closest leg is inside ``matchThresholdMeters`` only the legs inside it
//  compete, and off the trail the whole tolerance stays. `RouteProfile`
//  keeps the same bar.
//
//  That bar must not carry the window away. On an out-and-back whose legs
//  are 5 m apart, a hiker who left the way out at its first kilometre for a
//  viewpoint 76 m east stood 71 m from the way back, 4 km along and outside
//  the window. Nothing in the window was on the trail, so the whole line was
//  searched, and the capped bar left the way back alone: the reading moved
//  there, the window with it, and walking on along the way out read as the
//  way back from then on. So while the window's closest leg is within the
//  tolerance of the whole line's, the two are tied and the window's reading
//  stands, off the trail for the moment; only a leg elsewhere nearer by more
//  than the tolerance moves it.
//
//  That first candidate is a guess, so it is shown and not kept. Once a match
//  says where the hiker is, the next fix is looked for in the window around
//  it, and the course can choose only among the legs inside that window. A
//  hiker on the way home who opened the app standing still was put on the way
//  out by the guess, and kept there every step home: the window around it held
//  only the outbound leg. So until there is a position, a fix with no course
//  sets none, and the first fix with a course does.
//
//  The guess is still the best one to hand. ``forgetPosition()`` keeps the
//  position it lets go of, as a tie-break and never as a window: among legs a
//  fix with no course cannot tell apart, the one nearest where the hiker last
//  was wins, and the first candidate only on a fresh start, with nothing to go
//  on. A hiker who has not moved since reads where they were. That matters
//  most at a trailhead a loop or an out-and-back both starts and ends at. The
//  watch's Stop is on the Record tab, so the map a hiker goes back to after it
//  always starts with a forget (see `WatchFollowClaim`), and the first
//  candidate there is the start: the whole trail still to walk, read off a
//  walk that has just finished it.
//
//  The phone shares this file's constants but not, on every path, its rule
//  (#836). Its foreground follow lets continuity decide and asks the course
//  for a second opinion that wins only after a run of contrary fixes
//  (`FollowAnchor`): a fix a second can afford that patience. Its background
//  feed, whose fixes are hundreds of metres apart, cannot — so it lets the
//  course win at once, as this does, and goes one step further: it will
//  search the whole route for a leg running with the hiker, where this keeps
//  to its window while anything in it is on the trail.
//
//  ## Scale
//
//  Distances are measured along the *decimated* line the watch was sent and
//  reported on the *trail's* scale — see ``WatchTrailPackage/totalDistanceMeters``.
//  Dropping points shortens a line, so the two differ, and a hiker must not be
//  told a trail is shorter than the phone says it is.
//
//  ## Pauses
//
//  A leg the recording was paused across — ``WatchTrailPackage/pauseIndices``
//  — has no length on the line and is never matched, the rule `RouteProfile`
//  keeps on the phone (#962). It is a drive or a lift between two recorded
//  pieces: counted, it would stretch the line the scale is taken from and
//  squeeze every reading after it; matched, it would call a car park the
//  trail.
//

import Foundation

/// Where along a trail a fix fell, and how far off it.
public struct WatchRouteTracker: Sendable, Equatable {
    /// How far off the line a fix may be and still count as on the trail.
    ///
    /// The same 75 m `RouteProfile.followMatchThresholdMeters` uses, and
    /// deliberately the same number rather than a watch-sized one: a hiker
    /// looking at a phone and a watch on the same walk must not be told they
    /// are on the trail by one and off it by the other.
    public static let matchThresholdMeters: Double = 75

    /// How far along the line, either side of the last match, a fix is
    /// searched before the whole trail is considered.
    ///
    /// `RouteProfile.continuitySearchRadiusMeters` is 1000 m and this is the
    /// same figure for the same reason: a hiker covers a couple of metres
    /// between fixes, so it is orders of magnitude more slack than walking
    /// needs, sized to absorb a run of rejected fixes or a screen that was
    /// asleep rather than ordinary movement.
    public static let continuityWindowMeters: Double = 1000

    /// How much further from the line a candidate may sit and still count as
    /// tied with the closest one, and so be eligible for the course and
    /// continuity tie-breaks. `RouteProfile.tieBreakToleranceMeters`, for the
    /// reason it gives: wide enough to cover the two legs of an out-and-back
    /// sampled a few metres apart, narrow enough that genuinely different
    /// ground is not a contender. Never past ``matchThresholdMeters`` while
    /// the closest is inside it — see ``tieBreakBar(closestOffRouteMeters:)``.
    public static let tieBreakToleranceMeters: Double = 20

    /// How far from the line a candidate may sit and still be tied with the
    /// closest one, `closest` metres off.
    ///
    /// ``tieBreakToleranceMeters`` beyond the closest, except that while the
    /// closest is on the trail the bar stops at ``matchThresholdMeters``: a
    /// leg on the trail is never traded for one off it (#1971). This file's
    /// header has why. `RouteProfile.tieBreakBar(closestOffRouteMeters:matchRadius:)`
    /// at the follow's radius, the same rule spelled again because this
    /// package cannot import that one, and `WatchFixPolicyParityTests` holds
    /// the two together. The phone's takes the radius as an argument because
    /// its photo matcher counts 100 m as on the route; the watch matches
    /// nothing but the follow.
    ///
    /// It never rises as the closest falls, so a scan can drop whatever the
    /// best so far puts past it: the final bar is no higher.
    public static func tieBreakBar(closestOffRouteMeters closest: Double) -> Double {
        let bar = closest + tieBreakToleranceMeters
        guard closest <= matchThresholdMeters else { return bar }
        return min(bar, matchThresholdMeters)
    }

    /// Whether a fix the continuity window held nothing on the trail for is
    /// still read in the window, its closest leg `windowClosest` metres off,
    /// when the whole line's closest, `routeClosest` metres off, lies outside
    /// it: while that one is on the trail and the window's is within
    /// ``tieBreakToleranceMeters`` of it. Otherwise the capped bar leaves an
    /// out-and-back's other leg alone to choose, kilometres along, and the
    /// window moves there with it and never comes back. This file's header
    /// has the walk that found it.
    /// `RouteProfile.keepsWindowReading(windowClosestOffRouteMeters:routeClosestOffRouteMeters:)`
    /// is the same rule, and `WatchFixPolicyParityTests` holds the two
    /// together.
    public static func keepsWindowReading(
        windowClosestOffRouteMeters windowClosest: Double,
        routeClosestOffRouteMeters routeClosest: Double
    ) -> Bool {
        routeClosest <= matchThresholdMeters
            && windowClosest <= routeClosest + tieBreakToleranceMeters
    }

    /// How far a segment's direction may differ from the hiker's own course
    /// and still count as the way they are going.
    /// `RouteProfile.courseAgreementDegrees`, and the same 90°: the two legs
    /// of an out-and-back are 180° apart, so this survives a great deal of
    /// noise in either the reported course or the individual segment.
    public static let courseAgreementDegrees: Double = 90

    /// How close two candidates' distances from the last match must be before
    /// continuity is treated as having nothing to say.
    ///
    /// A metre, and it exists because the case it settles is *exactly* tied.
    /// An out-and-back is symmetric about its turn, so once the anchor is
    /// there the outbound and return candidates are equidistant to within
    /// floating-point noise, and a plain `<` picks whichever way the last ulp
    /// fell — the same fix reading as 25% or 75% complete depending on
    /// rounding. Below this the scan's own order decides instead, which is
    /// deterministic and under-reports progress rather than claiming a hiker
    /// is nearly home.
    public static let continuityTieMeters: Double = 1

    /// What one fix resolved to.
    public struct Position: Equatable, Sendable {
        /// How far along the trail, on the trail's own scale.
        public var distanceAlongRouteMeters: Double
        /// What is left of the trail ahead.
        public var remainingMeters: Double
        /// `0...1` along the trail.
        public var fractionComplete: Double
        /// How far the fix fell from the line, whether or not that was close
        /// enough to count.
        ///
        /// Reported for the unmatched case too, which is the point: a hiker
        /// who has walked off a trail is better served by "180 m off" than by
        /// a screen that simply stops saying anything.
        public var offRouteMeters: Double
        /// The *trail's* height where the fix was matched, not the altitude
        /// the receiver reported. The same choice `SharedTrailSnapshot.LiveFix`
        /// makes, so the two agree: GPS vertical noise is not a trail's
        /// elevation.
        public var trailElevationMeters: Double?
        /// The point on the *trail* the fix was matched to, rather than the
        /// coordinate the receiver reported.
        ///
        /// Carried on the reading because the scan has already worked it out:
        /// it is the projection onto the winning segment, which is the same
        /// arithmetic ``offRouteMeters`` is the length of. The alternative is
        /// to hand a caller ``distanceAlongRouteMeters`` and have it find the
        /// point again, and there is no cheap way to do that outside this
        /// type — the cumulative distances that make it exact are private
        /// here, and a caller without them can only guess at the line by
        /// index, which is wrong by however unevenly the route was sampled.
        ///
        /// The same choice `SharedTrailSnapshot.LiveFix` makes, so a watch and
        /// a widget draw the hiker in the same place: a dot at the raw fix
        /// sits beside the line whenever GPS is noisy.
        public var trailCoordinate: SharedTrailSnapshot.CodableCoordinate
        /// Whether the fix was inside ``matchThresholdMeters``.
        public var isOnTrail: Bool
    }

    private let points: [WatchTrailPoint]
    /// Cumulative metres along the decimated line, aligned with `points`. A
    /// paused leg adds nothing — see this file's header.
    private let lineDistances: [Double]
    /// The legs a pause opened, by the index of the point they leave. Never
    /// matched against.
    ///
    /// ``WatchTrailPackage/pausedLegs``, which the map's dotted stretches are
    /// made of, so the leg the map breaks is exactly the leg refused here.
    private let pausedSegments: Set<Int>
    /// Trail metres per line metre. See this file's header.
    private let scale: Double
    private let totalDistanceMeters: Double
    /// Where the last accepted match landed, in *line* metres. `nil` until
    /// there has been one, and again after ``forgetPosition()``, which is what
    /// makes the next fix a whole-line search.
    private var anchorLineDistance: Double?
    /// The anchor ``forgetPosition()`` let go of. Never a window to search,
    /// since the hiker may have walked on, but the tie-break between legs
    /// until a fix with a course says which one they are on — see this file's
    /// header.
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
                running += WatchGeodesy.distanceMeters(
                    fromLatitude: previous.latitude,
                    longitude: previous.longitude,
                    toLatitude: point.latitude,
                    longitude: point.longitude
                )
            }
            cumulative.append(running)
            previous = point
        }
        lineDistances = cumulative
        // A package claiming no length is degenerate — the phone sends
        // `Hike.distanceMeters`, which is measured from the route — but it
        // must not make every reading below collapse to zero, which is what
        // clamping to a zero total would do. The line's own length is what
        // "as measured" means, and the scale is then 1.
        totalDistanceMeters = package.totalDistanceMeters > 0
            ? package.totalDistanceMeters
            : running
        scale = running > 0 && package.totalDistanceMeters > 0
            ? package.totalDistanceMeters / running
            : 1
    }

    /// The trail's length, on the trail's own scale.
    public var trailLengthMeters: Double { totalDistanceMeters }

    /// What a fix at a coordinate reads on the trail's scale when it is
    /// matched to the leg that leaves point `leg`, by the projection
    /// ``advance(latitude:longitude:courseDegrees:)`` makes. So what the
    /// phone places on the line — a junction, in
    /// ``WatchTrailPackage/junctions`` — compares with a fix there directly,
    /// however far the sent line cuts the corner the coordinate is on.
    /// `nil` for a leg the line does not have.
    public func trailDistance(latitude: Double, longitude: Double, onLeg leg: Int) -> Double? {
        guard leg >= 0, leg + 1 < points.count else { return nil }
        let start = points[leg]
        let end = points[leg + 1]
        let projection = WatchGeodesy.project(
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

    /// Whether this tracker has a line to match against at all.
    public var isUsable: Bool { points.count > 1 }

    /// Forgets where the hiker was, so the next fix is searched against the
    /// whole trail, and the first one with a course says where they are again.
    /// Until then, where they were only breaks a tie — see this file's header.
    ///
    /// What a feed back after a gap wants, a resumed walk first among them:
    /// the stretch between a pause and a resume is unobserved by construction,
    /// and it can be longer than the continuity window — a hiker who paused at
    /// a saddle and resumed at the hut has moved further than any run of
    /// rejected fixes ever would. `WatchFollowClaim` names the other gaps.
    public mutating func forgetPosition() {
        if let anchorLineDistance { forgottenAnchorLineDistance = anchorLineDistance }
        anchorLineDistance = nil
    }

    /// Matches a fix, advancing the continuity anchor if it landed on the
    /// trail. With no anchor, only a fix with a course sets one: one without
    /// is a guess — see this file's header.
    ///
    /// - Parameter courseDegrees: the direction the hiker is travelling in,
    ///   clockwise from north. `nil` for a fix that does not carry one —
    ///   `CLLocation.course` is negative when the receiver cannot say, and a
    ///   stationary hiker is exactly when it cannot. Passing the negative
    ///   value through as a bearing would point the hiker due north and make
    ///   the tie-break worse than having none.
    ///
    /// `nil` only when there is no line to match against, which is a trail
    /// with nothing to measure rather than a hiker who has left one.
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
        // With no position yet, a fix with no course is a guess between legs,
        // and a guess kept would hold the window to it — see this file's
        // header.
        if isOnTrail, anchorLineDistance != nil || Self.isCourse(courseDegrees) {
            anchorLineDistance = match.lineDistance
        }
        let alongTrail = min(max(match.lineDistance * scale, 0), totalDistanceMeters)
        return Position(
            distanceAlongRouteMeters: alongTrail,
            remainingMeters: RouteProgress.remaining(along: alongTrail, of: totalDistanceMeters),
            // A position always carries a fraction: 0 on a trail of no length.
            fractionComplete: RouteProgress.fraction(along: alongTrail, of: totalDistanceMeters) ?? 0,
            offRouteMeters: match.offRouteMeters,
            trailElevationMeters: match.elevationMeters,
            trailCoordinate: match.coordinate,
            isOnTrail: isOnTrail
        )
    }

    private struct Candidate {
        var lineDistance: Double
        var offRouteMeters: Double
        var elevationMeters: Double?
        /// Where on this segment the fix projected — the point the dot is
        /// drawn at, found once here rather than looked up again later.
        var coordinate: SharedTrailSnapshot.CodableCoordinate
        /// Whether this leg runs the way the hiker is going. `false` when
        /// there was no course to compare with, which makes it a tie-break
        /// nobody wins rather than one everybody does.
        var runsWithTheHiker: Bool
    }

    /// The closest point on the line, preferring the continuity window.
    ///
    /// Two passes at worst, and the second is only reached when the hiker is
    /// genuinely nowhere near where they were. Each pass is a few hundred
    /// segments of tangent-plane arithmetic against a fix that arrives about
    /// once a second, which is nothing on this hardware — and a segment grid
    /// of the kind `TrailMatcherGraphIndex` keeps would be structure to
    /// maintain for a line that never changes.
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
        // A twin the whole line found is no reason to leave the window while
        // the window's own closest is tied with it: see
        // ``keepsWindowReading(windowClosestOffRouteMeters:routeClosestOffRouteMeters:)``.
        if let windowed, let whole, Self.keepsWindowReading(
            windowClosestOffRouteMeters: windowed.closestOffRouteMeters,
            routeClosestOffRouteMeters: whole.closestOffRouteMeters
        ) {
            return windowed.winner
        }
        return whole?.winner
    }

    /// What one scan found: the leg it chose, and how far off the closest
    /// leg it met lay, which is what the bar was set by.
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
            let projection = WatchGeodesy.project(
                latitude: latitude,
                longitude: longitude,
                onSegmentFromLatitude: start.latitude,
                longitude: start.longitude,
                toLatitude: end.latitude,
                longitude: end.longitude
            )
            // Everything past the bar the best so far sets can never win a
            // tie-break either — the final bar is no higher — so it is
            // dropped here rather than collected and sorted.
            guard projection.offRouteMeters <= Self.tieBreakBar(closestOffRouteMeters: closest) else { continue }
            closest = min(closest, projection.offRouteMeters)
            let segmentLength = lineDistances[index + 1] - lineDistances[index]
            contenders.append(
                Candidate(
                    lineDistance: lineDistances[index] + segmentLength * projection.fraction,
                    offRouteMeters: projection.offRouteMeters,
                    elevationMeters: elevation(from: start, to: end, fraction: projection.fraction),
                    coordinate: coordinate(from: start, to: end, fraction: projection.fraction),
                    runsWithTheHiker: runsWithTheHiker(projection, courseDegrees: courseDegrees)
                )
            )
        }
        // The running `closest` improved as the scan went, so the early
        // contenders were kept against a weaker bar than the late ones. This
        // is where they are all measured against the final one.
        let bar = Self.tieBreakBar(closestOffRouteMeters: closest)
        contenders.removeAll { $0.offRouteMeters > bar }
        return preferred(among: contenders).map { Scan(winner: $0, closestOffRouteMeters: closest) }
    }

    /// The winner among candidates that are all as near the line as each
    /// other: the hiker's direction first, then continuity, then the one the
    /// scan met first. With no position, continuity is with the one
    /// ``forgetPosition()`` let go of, if there was one.
    private func preferred(among contenders: [Candidate]) -> Candidate? {
        guard contenders.count > 1 else { return contenders.first }
        let agreeing = contenders.filter(\.runsWithTheHiker)
        let shortlist = agreeing.isEmpty ? contenders : agreeing
        guard let anchor = anchorLineDistance ?? forgottenAnchorLineDistance else { return shortlist.first }
        return shortlist.min { lhs, rhs in
            let left = abs(lhs.lineDistance - anchor)
            let right = abs(rhs.lineDistance - anchor)
            // `min(by:)` keeps what it already has when this says no, so an
            // answer of "too close to call" is the earlier candidate. See
            // ``continuityTieMeters``.
            guard abs(left - right) > Self.continuityTieMeters else { return false }
            return left < right
        }
    }

    /// Whether a segment runs the way the hiker is going — not when it lies
    /// square across their way, as the few metres joining an out-and-back's
    /// two legs do. `RouteProfile` reads that boundary the same way.
    private func runsWithTheHiker(
        _ projection: WatchGeodesy.SegmentProjection,
        courseDegrees: Double?
    ) -> Bool {
        guard Self.isCourse(courseDegrees), let courseDegrees,
              projection.dx != 0 || projection.dy != 0 else { return false }
        var difference = abs(projection.bearingDegrees - courseDegrees)
            .truncatingRemainder(dividingBy: 360)
        if difference > 180 { difference = 360 - difference }
        return difference < Self.courseAgreementDegrees
    }

    /// Whether `degrees` says which way the hiker is going. A caller passes
    /// `nil` when `CLLocation.course` is negative, but a value that is not a
    /// finite bearing is no course either.
    private static func isCourse(_ degrees: Double?) -> Bool {
        guard let degrees else { return false }
        return degrees.isFinite && degrees >= 0
    }

    /// The trail's height at a point part-way along a segment.
    ///
    /// Interpolated when both ends carry one, and otherwise whichever end
    /// does — a route whose elevations are partial is ordinary in imported
    /// GPX, and the nearer known height is a better answer than no height at
    /// all on a screen whose whole job is to say where the climbing is.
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

    /// The point part-way along a segment, interpolated the way the elevation
    /// above is.
    ///
    /// Straight-line in latitude and longitude rather than along a great
    /// circle, which is right at this scale: a decimated segment is metres to
    /// a couple of hundred metres long, and the two differ by far less than
    /// the width of the line this is drawn on.
    ///
    /// The longitude is interpolated along the *short* way round, so a
    /// segment straddling the antimeridian gives a point on the segment
    /// rather than one most of the way round the world.
    private func coordinate(
        from start: WatchTrailPoint,
        to end: WatchTrailPoint,
        fraction: Double
    ) -> SharedTrailSnapshot.CodableCoordinate {
        let longitudeDelta = WatchGeodesy.normalizedLongitudeDelta(end.longitude - start.longitude)
        return SharedTrailSnapshot.CodableCoordinate(
            latitude: start.latitude + (end.latitude - start.latitude) * fraction,
            longitude: WatchGeodesy.normalizedLongitudeDelta(
                start.longitude + longitudeDelta * fraction
            )
        )
    }
}
