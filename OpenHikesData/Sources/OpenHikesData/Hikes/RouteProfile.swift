//
//  RouteProfile.swift
//  OpenHikesData
//
//  Precomputed distance/elevation index for a route, built once in O(n) so that
//  scrubbing the elevation chart finds a map location in O(log n).
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesShared

nonisolated public struct RouteProfile: Sendable {
    /// How far off the route (in meters) a GPS fix can be and still count as
    /// "on the trail", for the in-app follow, the widget feed and the
    /// background tracker alike.
    public static let followMatchThresholdMeters: Double = 75

    /// How far a segment's direction may differ from the hiker's own course and
    /// still count as the way they are going. The two legs of an out-and-back
    /// are 180° apart, so at 90° the answer survives noise in the course and in
    /// the single segment.
    public static let courseAgreementDegrees: Double = 90
    /// How much farther off-route a segment may project and still be tied with
    /// the closest one. Wide enough for the two legs of an out-and-back sampled
    /// a few metres apart, narrow enough to leave out a different trail.
    /// ``tieBreakBar(closestOffRouteMeters:matchRadius:)`` caps it.
    public static let tieBreakToleranceMeters = 20.0
    /// How far along the route, either side of the last match, a fix is
    /// searched before the whole route is. Sized to absorb a run of rejected
    /// fixes or a backgrounded app, not ordinary movement.
    public static let continuitySearchRadiusMeters = 1000.0

    /// How much of the route a fix may be searched against when the continuity
    /// window holds nothing on-route.
    public enum SearchScope: Sendable {
        /// Fall back to the rest of the route: the hiker may have reopened the
        /// app somewhere else entirely.
        case wholeRoute
        /// Stay inside the window around the last match. Live follow turns to
        /// this once a whole-route scan has come up empty: see
        /// ``OffRouteSearchPolicy``.
        case continuityWindow
    }

    /// Upper bound on how many points the elevation chart is asked to draw. One
    /// per two device pixels is already past what a 390 pt chart resolves at
    /// 3×, and every further one is main-thread cost at drag frequency.
    public static let plottedSampleBudget = 500

    /// All route coordinates, in order.
    public let coordinates: [CLLocationCoordinate2D]
    /// Cumulative metres from the start, aligned with `coordinates`, ascending.
    /// Walked metres: a leg a pause opened adds nothing (``RouteBoundary``).
    public let distances: [Double]
    /// Points that carry elevation, for charting, thinned to
    /// ``plottedSampleBudget`` on long routes. The route's true high and low
    /// points always survive, so ``elevationRange`` is exact.
    public let samples: [ElevationSample]
    /// Where along the route the recording was paused, in metres from the
    /// start: where the two recorded pieces meet. One entry per distinct
    /// distance, in order, so two pauses with a single fix between them are one
    /// place, and one rule on the chart.
    public let pauseDistances: [Double]
    /// What the route's *undownsampled* elevations add up to, for anything
    /// describing the trail itself. ``elevationRange`` is the plotted samples',
    /// which is right for the chart's y-scale; a climb total cannot be read off
    /// those, because thinning removes the little rises.
    public let elevation: RouteElevationSummary
    /// Every height on the route with what the route had climbed and dropped on
    /// reaching it. See ``climb(from:to:)``.
    let climbMarks: [ClimbMark]

    private let sampleDistances: [Double]
    /// The segments a pause opened, by the index of the point they leave
    /// (`coordinates[i]` to `coordinates[i + 1]`). Never matched against: see
    /// ``RouteBoundary``.
    let pausedSegments: Set<Int>

    public init(route: [RouteCoordinate]) {
        self = Self.build(
            route: route,
            onPoint: { _, _ in /* nothing else needs the walk */ },
            shouldContinue: { true }
        )
    }

    /// - Parameter onPoint: called once per route point, in order, with the
    ///   length of the leg arriving at it
    ///   (``RouteCoordinate/legMeters(from:)``, 0 for the first), so a caller
    ///   that needs those lengths too does not walk the route a second time.
    ///   Not called for the points after a cancellation, which throws rather
    ///   than returning a partial profile.
    public static func cancellable(
        route: [RouteCoordinate],
        onPoint: (RouteCoordinate, Double) -> Void = { _, _ in /* no-op default */ }
    ) throws(CancellationError) -> Self {
        let profile = Self.build(route: route, onPoint: onPoint) {
            !Task.isCancelled
        }
        guard !Task.isCancelled else { throw CancellationError() }
        return profile
    }

    private init(
        coordinates: [CLLocationCoordinate2D],
        distances: [Double],
        samples: [ElevationSample],
        pauseDistances: [Double],
        pausedSegments: Set<Int>,
        elevation: RouteElevationSummary,
        climbMarks: [ClimbMark]
    ) {
        self.coordinates = coordinates
        self.distances = distances
        self.samples = samples
        self.pauseDistances = pauseDistances
        self.pausedSegments = pausedSegments
        self.elevation = elevation
        self.climbMarks = climbMarks
        sampleDistances = samples.map(\.distanceMeters)
    }

    private static func build(
        route: [RouteCoordinate],
        onPoint: (RouteCoordinate, Double) -> Void,
        shouldContinue: () -> Bool
    ) -> Self {
        var routeCoordinates: [CLLocationCoordinate2D] = []
        var routeDistances: [Double] = []
        var routeSamples: [ElevationSample] = []
        var routePauseDistances: [Double] = []
        let routePausedSegments = Set(route.trailRuns.pausedLegs)
        var elevations = ElevationAccumulator()
        var routeClimbMarks: [ClimbMark] = []
        routeCoordinates.reserveCapacity(route.count)
        routeDistances.reserveCapacity(route.count)

        var cumulative = 0.0
        var previous: RouteCoordinate?
        // Counted here and never again: see ``ElevationSample``.
        var repeatIndex = 0
        var lastSampleDistance: Double?
        for (index, point) in route.enumerated() {
            if index.isMultiple(of: 255), !shouldContinue() { break }
            let coordinate = point.clCoordinate
            let segment = previous.map(point.legMeters(from:)) ?? 0
            cumulative += segment
            previous = point
            routeCoordinates.append(coordinate)
            routeDistances.append(cumulative)
            // A boundary describes the leg arriving at a point, leg `index -
            // 1`, so a pause named on the first point opens nothing.
            let resumes = routePausedSegments.contains(index - 1)
            if resumes, routePauseDistances.last != cumulative {
                routePauseDistances.append(cumulative)
            }
            elevations.record(point)
            // A stored hike can still hold a height that is not a number. In
            // `samples` it would win its bucket in the thinning below, since
            // every comparison against a NaN is false, and drop the summit; and
            // the chart's `==` would never hold, so its body would be rebuilt
            // at drag frequency.
            if let pointElevation = point.elevation, pointElevation.isFinite {
                repeatIndex = lastSampleDistance == cumulative ? repeatIndex + 1 : 0
                lastSampleDistance = cumulative
                Self.append(
                    ElevationSample(
                        distanceMeters: cumulative,
                        elevation: pointElevation,
                        resumesAfterPause: resumes,
                        repeatIndex: repeatIndex
                    ),
                    to: &routeSamples,
                    mergingRepeats: false
                )
                routeClimbMarks.append(ClimbMark(distanceMeters: cumulative, accumulated: elevations))
            }
            onPoint(point, segment)
        }

        let plotted = Self.downsampledForDrawing(routeSamples)
        return Self(
            coordinates: routeCoordinates,
            distances: routeDistances,
            samples: plotted,
            pauseDistances: routePauseDistances,
            pausedSegments: routePausedSegments,
            elevation: RouteElevationSummary(elevations),
            climbMarks: routeClimbMarks
        )
    }

    /// Adds `sample` to a series in route order.
    ///
    /// The fixes either side of a pause stand at the same distance, and both
    /// heights are kept, because the chart's step between them is the pause. A
    /// sample after the resume at that distance folds into it. `mergingRepeats`
    /// folds two plain samples at one distance too, which only the thinned
    /// series does.
    ///
    /// A fold keeps the identity of the sample whose height it keeps, the later
    /// one, so an identity names the same height in every series it appears in.
    private static func append(
        _ sample: ElevationSample,
        to series: inout [ElevationSample],
        mergingRepeats: Bool
    ) {
        guard let last = series.last, sample.distanceMeters <= last.distanceMeters else {
            series.append(sample)
            return
        }
        if sample.resumesAfterPause, !last.resumesAfterPause {
            series.append(sample)
        } else if last.resumesAfterPause || sample.resumesAfterPause || mergingRepeats {
            series[series.count - 1] = ElevationSample(
                distanceMeters: sample.distanceMeters,
                elevation: sample.elevation,
                resumesAfterPause: last.resumesAfterPause || sample.resumesAfterPause,
                repeatIndex: sample.repeatIndex
            )
        } else {
            series.append(sample)
        }
    }

    /// Thins the elevation samples down to ``plottedSampleBudget`` for drawing.
    /// Routes at or under the budget are returned untouched.
    ///
    /// Not a plain stride, because the chart derives its axes from what is
    /// plotted: stepping over the summit would run the line off its y-scale,
    /// and dropping the last sample would put the hiker's position past the end
    /// of the graph. So the first and last samples are kept, and the rest are
    /// split into equal buckets that each give their lowest and highest point
    /// in route order.
    private static func downsampledForDrawing(_ samples: [ElevationSample]) -> [ElevationSample] {
        // Two per bucket, plus the reserved first and last.
        let bucketCount = (plottedSampleBudget - 2) / 2
        guard samples.count > plottedSampleBudget, bucketCount > 0 else { return samples }

        let last = samples.count - 1
        var picked: [Int] = [0]
        picked.reserveCapacity(plottedSampleBudget)

        let interiorCount = last - 1
        for bucket in 0..<bucketCount {
            let start = 1 + interiorCount * bucket / bucketCount
            let end = 1 + interiorCount * (bucket + 1) / bucketCount
            guard start < end else { continue }

            var lowest = start
            var highest = start
            for index in start..<end {
                if samples[index].elevation < samples[lowest].elevation {
                    lowest = index
                }
                if samples[index].elevation > samples[highest].elevation {
                    highest = index
                }
            }
            if lowest == highest {
                picked.append(lowest)
            } else {
                picked.append(min(lowest, highest))
                picked.append(max(lowest, highest))
            }
        }
        picked.append(last)

        // A stationary stretch can repeat a distance, and `Charts` plots by
        // distance: ``append(_:to:mergingRepeats:)`` keeps the later point, so
        // the series still ends at the route's end.
        //
        // Every picked sample keeps the identity the route gave it. Numbered
        // again here, it would change as a recording grows.
        //
        // A pause whose resumed sample was not picked is carried to the next
        // sample that was, so the flag still means that a pause falls between a
        // sample and the one plotted before it.
        var plotted: [ElevationSample] = []
        plotted.reserveCapacity(picked.count)
        var previousIndex = -1
        for index in picked {
            let sample = samples[index]
            let resumes = samples[(previousIndex + 1)...index].contains(where: \.resumesAfterPause)
            previousIndex = index
            append(
                ElevationSample(
                    distanceMeters: sample.distanceMeters,
                    elevation: sample.elevation,
                    resumesAfterPause: resumes,
                    repeatIndex: sample.repeatIndex
                ),
                to: &plotted,
                mergingRepeats: true
            )
        }
        return plotted
    }

    /// Elevation min…max across the plotted samples, if any. Relies on
    /// ``build(route:onPoint:shouldContinue:)`` admitting no NaN, which
    /// `minAndMax()` can return as a bound and `ClosedRange` traps on.
    public var elevationRange: ClosedRange<Double>? {
        samples.lazy.map(\.elevation).minAndMax().map { $0.min...$0.max }
    }

    /// The route's full length in metres.
    public var totalDistanceMeters: Double { distances.last ?? 0 }

    /// How far along the route a distance is, as a fraction of the whole,
    /// clamped to 0…1. `nil` for a route with no length. ``RouteProgress``,
    /// which the widget, the Live Activity and the watch call too, so that all
    /// show one percentage.
    public func fractionComplete(atDistance distance: Double) -> Double? {
        RouteProgress.fraction(along: distance, of: totalDistanceMeters)
    }

    /// Distance still to walk from a position along the route, in metres.
    public func remainingDistanceMeters(atDistance distance: Double) -> Double {
        RouteProgress.remaining(along: distance, of: totalDistanceMeters)
    }

    /// Map coordinate at a distance along the route, interpolated within the
    /// bracketing segment. O(log n).
    ///
    /// At a join the fix *before* the pause answers. So past the end it is the
    /// *first* point at the last distance, which is not the last point where
    /// the route ends on a pause.
    public func coordinate(atDistance target: Double) -> CLLocationCoordinate2D? {
        guard let firstDistance = distances.first, let lastDistance = distances.last,
              let firstCoordinate = coordinates.first
        else { return nil }
        if target <= firstDistance { return firstCoordinate }
        if target >= lastDistance { return coordinates[distances.partitioningIndex { $0 >= lastDistance }] }

        let upper = distances.partitioningIndex { $0 >= target }
        let lower = upper - 1
        let segmentLength = distances[upper] - distances[lower]
        guard segmentLength > 0 else { return coordinates[upper] }
        let fraction = (target - distances[lower]) / segmentLength
        return RouteGeometry.interpolate(
            from: coordinates[lower],
            to: coordinates[upper],
            fraction: fraction
        )
    }

    /// Elevation sample nearest to a distance along the route. O(log n).
    public func sample(atDistance target: Double) -> ElevationSample? {
        nearestIndex(in: sampleDistances, to: target).map { samples[$0] }
    }

}

// MARK: - Matching a live fix onto the route

/// The GPS-matching half, used only by the live-follow and background paths.
nonisolated extension RouteProfile {
    /// The nearest point of the trail to `coordinate`: how far along the route
    /// it is, how far off the route `coordinate` is, and the point itself,
    /// which its distance alone cannot always name across a pause
    /// (``RouteBoundary``). `nil` for a route with no walked leg. O(n).
    ///
    /// A loop, an out-and-back or a switchback brings two parts of a route
    /// within GPS noise of each other. Among the parts tied for the nearest:
    ///
    /// - With a `referenceDistance`, the last match, the one nearest to it
    ///   wins, so that noise cannot flip the match to the other leg.
    /// - Without one, a part that runs the way of `heading` wins, and then the
    ///   earliest: a hiker who has just set off is at the start.
    /// - `headingOverridesReference` asks the course first all the same. It is
    ///   a second opinion for a hiker who may have turned back
    ///   (`FollowAnchor`), and not for every fix: one noisy course would move
    ///   the match to another leg.
    public func nearestPoint(
        to coordinate: CLLocationCoordinate2D,
        near referenceDistance: Double? = nil,
        heading: CLLocationDirection? = nil,
        headingOverridesReference: Bool = false,
        scope: SearchScope = .wholeRoute
    ) -> (distanceAlongRoute: Double, offRouteMeters: Double, coordinate: CLLocationCoordinate2D)? {
        guard !coordinates.isEmpty else { return nil }
        guard coordinates.count > 1 else {
            let only = coordinates[0]
            let offset = RouteGeometry.distanceMeters(from: coordinate, to: only)
            return (0, offset, only)
        }
        let course = referenceDistance == nil || headingOverridesReference ? heading : nil
        return nearestCandidate(
            to: coordinate,
            near: referenceDistance,
            course: course,
            scope: scope
        ).map(match(of:))
    }

    /// The nearest point of the trail, with a usable course outranking
    /// continuity on every fix, as in the watch's `WatchRouteTracker`.
    ///
    /// For the background feed, whose fixes come every five hundred metres or
    /// so at best. Waiting for three of them to disagree with continuity, as
    /// `FollowAnchor` does, would hold a hiker on the wrong leg of an
    /// out-and-back for a kilometre and a half, and the walk home would never
    /// reach the end.
    ///
    /// The continuity window around `referenceDistance` is asked first, and a
    /// winner running the hiker's way is the answer. Otherwise the whole route
    /// is asked, because one fix can carry a hiker past the window onto the
    /// return leg. Its winner replaces the window's only when it runs the
    /// hiker's way and is itself on the trail.
    ///
    /// The price is a jump to another leg for one fix with a wrong course,
    /// which the next honest one takes back. With no course or no reference
    /// this is
    /// ``nearestPoint(to:near:heading:headingOverridesReference:scope:)``
    /// exactly.
    public func nearestPointHeadingFirst(
        to coordinate: CLLocationCoordinate2D,
        near referenceDistance: Double?,
        heading: CLLocationDirection?
    ) -> (distanceAlongRoute: Double, offRouteMeters: Double, coordinate: CLLocationCoordinate2D)? {
        guard let referenceDistance, let heading, coordinates.count > 1 else {
            return nearestPoint(to: coordinate, near: referenceDistance, heading: heading)
        }
        guard let windowed = nearestCandidate(
            to: coordinate,
            near: referenceDistance,
            course: heading,
            scope: .wholeRoute
        ) else { return nil }
        guard !Self.runs(windowed, with: heading) else { return match(of: windowed) }

        let candidates = candidates(for: coordinate, in: segments)
        guard let closest = Self.closest(candidates) else { return match(of: windowed) }
        let routeWide = Self.breakTie(among: candidates, closest: closest, anchor: referenceDistance, course: heading)
        guard Self.runs(routeWide, with: heading),
              routeWide.offRouteMeters <= Self.followMatchThresholdMeters else {
            return match(of: windowed)
        }
        return match(of: routeWide)
    }

    /// The nearest point of the trail as the plain search answers it with no
    /// reference, except that among the projections tied with the closest one,
    /// the closest that `isPreferred` accepts wins.
    ///
    /// For a caller that knows which stretches count, as a finished walk knows
    /// what it covered: the start-of-route tie-break would answer the outbound
    /// leg for a walk that covered only the return.
    ///
    /// `matchRadius` is how far off the route the caller counts a point as on
    /// it, and caps the tie
    /// (``tieBreakBar(closestOffRouteMeters:matchRadius:)``). The photo
    /// matcher's is 100 m: held to the follow's 75, a photograph nearer the leg
    /// the walk did not cover would be refused.
    public func nearestPoint(
        to coordinate: CLLocationCoordinate2D,
        matchRadius: Double,
        preferring isPreferred: (Double) -> Bool
    ) -> (distanceAlongRoute: Double, offRouteMeters: Double, coordinate: CLLocationCoordinate2D)? {
        guard coordinates.count > 1 else { return nearestPoint(to: coordinate) }
        let candidates = candidates(for: coordinate, in: segments)
        guard let closest = Self.closest(candidates) else { return nil }
        let preferred = Self.closest(
            Self.tied(with: closest, among: candidates, matchRadius: matchRadius)
                .filter { isPreferred($0.distanceAlongRoute) }
        )
        return match(of: preferred ?? Self.breakTie(
            among: candidates,
            closest: closest,
            anchor: 0,
            matchRadius: matchRadius
        ))
    }

    /// `candidate` as the searches answer it.
    private func match(
        of candidate: NearestCandidate
    ) -> (distanceAlongRoute: Double, offRouteMeters: Double, coordinate: CLLocationCoordinate2D) {
        let projected = RouteGeometry.interpolate(
            from: coordinates[candidate.segmentIndex],
            to: coordinates[candidate.segmentIndex + 1],
            fraction: candidate.fraction
        )
        return (candidate.distanceAlongRoute, candidate.offRouteMeters, projected)
    }

    /// The search both matchers share, on a route of at least two points.
    /// `course` is the one the tie-break consults, or `nil` for continuity
    /// alone.
    private func nearestCandidate(
        to coordinate: CLLocationCoordinate2D,
        near referenceDistance: Double?,
        course: CLLocationDirection?,
        scope: SearchScope
    ) -> NearestCandidate? {
        let range = referenceDistance.map(candidateSegmentRange(near:)) ?? segments
        var candidates = candidates(for: coordinate, in: range)
        var closest = Self.closest(candidates)

        // Nothing on the trail near the last match: the hiker may have reopened
        // the app somewhere else, so the rest of the route is asked, once.
        let windowClosest = closest?.offRouteMeters ?? .infinity
        if scope == .wholeRoute, range != segments, windowClosest > Self.followMatchThresholdMeters {
            // The window leads, so that it keeps a draw with the rest of the
            // route, both for the closest and between two at one distance. The
            // sort is not segment order: just past a pause the two part.
            let whole = candidates
                + self.candidates(for: coordinate, in: segments.lowerBound..<range.lowerBound)
                + self.candidates(for: coordinate, in: range.upperBound..<segments.upperBound)
            guard let routeClosest = Self.closest(whole) else { return nil }
            if !Self.keepsWindowReading(
                windowClosestOffRouteMeters: windowClosest,
                routeClosestOffRouteMeters: routeClosest.offRouteMeters
            ) {
                closest = routeClosest
                candidates = whole.sorted { $0.distanceAlongRoute < $1.distanceAlongRoute }
            }
        }
        guard let closest else { return nil }
        return Self.breakTie(among: candidates, closest: closest, anchor: referenceDistance ?? 0, course: course)
    }

    /// Every segment of the route, by the index of the point it leaves.
    private var segments: Range<Int> { 0..<max(0, coordinates.count - 1) }

    /// The segments within ``continuitySearchRadiusMeters`` of
    /// `referenceDistance`. The reference is clamped to the route first,
    /// because a stale one past either end would leave an empty range and
    /// nothing to match against.
    public func candidateSegmentRange(
        near referenceDistance: Double
    ) -> Range<Int> {
        let segmentCount = max(0, coordinates.count - 1)
        guard segmentCount > 0 else { return 0..<0 }

        let reference = min(max(referenceDistance, 0), totalDistanceMeters)
        let lowerDistance = max(
            0,
            reference - Self.continuitySearchRadiusMeters
        )
        let upperDistance = min(
            totalDistanceMeters,
            reference + Self.continuitySearchRadiusMeters
        )
        let firstPointAtOrAfterLower = distances.partitioningIndex { distance in
            distance >= lowerDistance
        }
        let firstPointAfterUpper = distances.partitioningIndex { distance in
            distance > upperDistance
        }
        let lowerSegment = max(0, firstPointAtOrAfterLower - 1)
        let upperSegment = min(
            segmentCount,
            max(lowerSegment + 1, firstPointAfterUpper)
        )
        return lowerSegment..<upperSegment
    }

    private struct NearestCandidate {
        let distanceAlongRoute: Double
        let segmentIndex: Int
        /// Kept whole, so only the tie-break pays for the bearing's `atan2`.
        let projection: RouteGeometry.SegmentProjection
        var offRouteMeters: Double { projection.offRouteMeters }
        var fraction: Double { projection.fraction }
        var bearingDegrees: Double { projection.bearingDegrees }
    }

    /// `coordinate` projected onto each segment of `range`, in route order. A
    /// paused leg has none (``RouteBoundary``), and neither has a coordinate
    /// that is not a place.
    private func candidates(for coordinate: CLLocationCoordinate2D, in range: Range<Int>) -> [NearestCandidate] {
        range.compactMap { index in
            guard !pausedSegments.contains(index) else { return nil }
            let projection = RouteGeometry.project(
                coordinate,
                onSegmentFrom: coordinates[index],
                to: coordinates[index + 1]
            )
            guard projection.offRouteMeters.isFinite else { return nil }
            var along = distances[index]
                + projection.fraction * (distances[index + 1] - distances[index])
            // The join's own distance reads as the fix *before* the pause
            // (``coordinate(atDistance:)``), so a fix at the very start of the
            // piece after it is put just past the join. Otherwise a hiker
            // beside where the recording resumed would be drawn a drive away.
            if along == distances[index], index > 0, pausedSegments.contains(index - 1) {
                along = along.nextUp
            }
            return NearestCandidate(distanceAlongRoute: along, segmentIndex: index, projection: projection)
        }
    }

    /// The candidate least far off the route, and the first of several.
    private static func closest(_ candidates: [NearestCandidate]) -> NearestCandidate? {
        candidates.min { $0.offRouteMeters < $1.offRouteMeters }
    }

    /// How far off the route a projection may fall and still be tied with the
    /// closest one, `closest` metres off.
    ///
    /// ``tieBreakToleranceMeters`` beyond the closest, but no farther than
    /// `matchRadius` while the closest is inside it: a projection on the route
    /// and one off it are not two readings of one place, and letting the second
    /// win would read a hiker beside the trail as off it. With the closest off
    /// the route the whole tolerance stays, so that continuity keeps the
    /// reading steady there too.
    ///
    /// `matchRadius` is the radius the caller judges by,
    /// ``followMatchThresholdMeters`` for the follow: a bar below it refuses
    /// what the caller would have kept. `WatchRouteTracker` keeps the follow's
    /// bar, and `WatchFixPolicyParityTests` holds the two to one rule.
    public static func tieBreakBar(closestOffRouteMeters closest: Double, matchRadius: Double) -> Double {
        let bar = closest + tieBreakToleranceMeters
        guard closest <= matchRadius else { return bar }
        return min(bar, matchRadius)
    }

    /// Whether a fix the continuity window held nothing on the trail for is
    /// still read in the window, its closest `windowClosest` metres off, when
    /// the whole route's closest, `routeClosest` metres off, lies outside it.
    ///
    /// Yes while the route's closest is on the trail and the window's is within
    /// ``tieBreakToleranceMeters`` of it: two that close are one tie, and the
    /// far one is the other leg of an out-and-back, kilometres along. Moved
    /// there by a few metres' step aside, the hiker would be read on the wrong
    /// leg for the rest of the walk. Only a projection nearer by more than the
    /// tolerance is the hiker somewhere else.
    ///
    /// With the route's closest off the trail the answer moves no anchor, and
    /// the window's projections compete under the whole tolerance.
    /// `WatchRouteTracker` keeps the same rule, and `WatchFixPolicyParityTests`
    /// holds the two to one.
    public static func keepsWindowReading(
        windowClosestOffRouteMeters windowClosest: Double,
        routeClosestOffRouteMeters routeClosest: Double
    ) -> Bool {
        routeClosest <= followMatchThresholdMeters
            && windowClosest <= routeClosest + tieBreakToleranceMeters
    }

    /// The candidates tied with `closest`, itself among them.
    private static func tied(
        with closest: NearestCandidate,
        among candidates: [NearestCandidate],
        matchRadius: Double
    ) -> [NearestCandidate] {
        let bar = tieBreakBar(closestOffRouteMeters: closest.offRouteMeters, matchRadius: matchRadius)
        return candidates.filter { $0.offRouteMeters <= bar }
    }

    /// Of the candidates tied with `closest`, those that run the hiker's way if
    /// any does, and of them the one nearest `anchor` along the route.
    /// `closest` wins a draw, and then the first in `candidates`.
    private static func breakTie(
        among candidates: [NearestCandidate],
        closest: NearestCandidate,
        anchor: Double,
        course: CLLocationDirection? = nil,
        matchRadius: Double = followMatchThresholdMeters
    ) -> NearestCandidate {
        let tied = [closest] + tied(with: closest, among: candidates, matchRadius: matchRadius)
        let withCourse = tied.filter { runs($0, with: course) }
        return (withCourse.isEmpty ? tied : withCourse).min { left, right in
            abs(left.distanceAlongRoute - anchor) < abs(right.distanceAlongRoute - anchor)
        } ?? closest
    }

    /// Whether `candidate`'s segment runs the way the hiker is going. Never
    /// without a course, nor for a segment square across it, as the few metres
    /// joining an out-and-back's two legs are.
    private static func runs(
        _ candidate: NearestCandidate,
        with course: CLLocationDirection?
    ) -> Bool {
        guard let course else { return false }
        return RouteGeometry.bearingDifference(course, candidate.bearingDegrees) < courseAgreementDegrees
    }

    /// Index of the value in an ascending array closest to `target`. O(log n).
    /// The first of several equal values, for the reason
    /// ``coordinate(atDistance:)`` gives.
    private func nearestIndex(in sorted: [Double], to target: Double) -> Int? {
        guard let first = sorted.first, let last = sorted.last else { return nil }
        if target <= first { return 0 }
        if target >= last { return sorted.partitioningIndex { $0 >= last } }

        // The endpoints are handled above, so `upper - 1` is always valid.
        let upper = sorted.partitioningIndex { $0 >= target }
        let lower = upper - 1
        return abs(sorted[upper] - target) < abs(sorted[lower] - target) ? upper : lower
    }
}
