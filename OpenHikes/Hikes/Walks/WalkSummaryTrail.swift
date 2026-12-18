//
//  WalkSummaryTrail.swift
//  OpenHikes
//
//  The trail a walk's summary is drawn along (``WalkSummaryView``): the line
//  it was prepared from, its profile, and whether it is still the line the
//  walk was walked along.
//
//  Apart from the screen, which is body code: this is what decides whether
//  a walk's stretches may be drawn, on the graph and on the map.
//

import CoreLocation
import OpenHikesData
import SwiftUI

/// The line a walk summary was prepared from, and so what its `.task(id:)` is
/// keyed on — the route itself rather than a digest of it, which would walk
/// the whole line on every body pass, where `Array`'s `==` compares storage
/// first and stops at the first point that differs.
///
/// The line ``ShownLine`` has landed: empty until it does, and the same
/// storage until a new one lands, whatever is saved meanwhile.
nonisolated struct WalkSummaryRouteKey: Equatable, Sendable {
    let walkID: UUID
    let route: [RouteCoordinate]

    @MainActor
    init(walk: HikeWalk, line: ShownLine) {
        walkID = walk.id
        route = line.current?.route ?? []
    }
}

/// The current trail, as a walk summary needs it: its profile, and the
/// ``TrailWalkRecord/routeRevision(of:)`` the walk is compared against.
nonisolated struct WalkSummaryTrail: Sendable {
    let key: WalkSummaryRouteKey
    let profile: RouteProfile
    let revision: String

    @concurrent
    static func prepare(along key: WalkSummaryRouteKey) async throws(CancellationError) -> Self {
        assertOffMainThread("Walk summary route preparation must stay off the main thread")
        let built = try RouteProfile.cancellable(route: key.route)
        let signature = TrailWalkRecord.routeRevision(of: key.route)
        guard !Task.isCancelled else { throw CancellationError() }
        return Self(
            key: key,
            profile: built,
            revision: signature
        )
    }

    /// The prepared line must still be the one on screen as well as the
    /// walk's own. A new line can land before SwiftUI restarts its
    /// preparation task.
    @MainActor
    func matches(_ walk: HikeWalk, on line: ShownLine) -> Bool {
        key == WalkSummaryRouteKey(walk: walk, line: line) && walk.isAlong(revision: revision)
    }

    /// An edit during the off-main calculation invalidates the request just
    /// as leaving the summary does. Neither may apply its old geometry or
    /// move the camera to a route the calculation was never about.
    ///
    /// Asks ``ShownLine/isSettled`` as well, which a body cannot: it hears an
    /// edit at once, where the screen's own line moves only once the new one
    /// has been read.
    @MainActor
    func coveredSegments(
        of walk: HikeWalk,
        on line: ShownLine,
        using build: ([ClosedRange<Double>], RouteProfile) async -> [[CLLocationCoordinate2D]] = { ranges, profile in
            await WalkHighlight.segments(covering: ranges, along: profile)
        }
    ) async throws(CancellationError) -> [[CLLocationCoordinate2D]] {
        guard line.isSettled, matches(walk, on: line) else { throw CancellationError() }
        let segments = await build(walk.coverage.ranges, profile)
        guard !Task.isCancelled, line.isSettled, matches(walk, on: line) else { throw CancellationError() }
        return segments
    }
}

extension WalkSummaryTrail {
    /// What the graph says the walk covered: its stretches while the trail
    /// is still the one it was walked along, and none once it is not. The
    /// whole profile is then drawn as left out, because metres along the
    /// line that was walked say nothing about this one.
    @MainActor
    func chartCoverage(of walk: HikeWalk, on line: ShownLine) -> ElevationChartCoverage {
        ElevationChartCoverage(ranges: matches(walk, on: line) ? walk.coverage.ranges : [])
    }

    /// Where the graph's tracker stands as the summary opens: the furthest
    /// point the walk reached, which is where the hiker left the trail, held
    /// to the line. The trailhead, as on the hike's own screen, for a trail
    /// that has changed since.
    @MainActor
    func trackerStart(of walk: HikeWalk, on line: ShownLine) -> Double {
        guard matches(walk, on: line) else { return 0 }
        return min(max(walk.furthestDistanceMeters, 0), profile.totalDistanceMeters)
    }
}

/// What a walk's summary leads with — see ``WalkSummaryCoverage``.
nonisolated enum WalkSummaryGraph {
    /// Nothing to draw a graph from: a trail with no heights, or a walk
    /// whose hike has gone. The bar alone, as the summary always drew it.
    case bar
    /// The line is still being read or measured: the bar, with the graph's
    /// room kept under it, so what follows does not move when it lands.
    case pending
    /// The trail's profile, and what of it the walk covered.
    case profile(RouteProfile, ElevationChartCoverage)

    /// - Parameter trail: The trail the summary has prepared, which may be
    ///   an earlier line's for the moment between an edit and the next
    ///   preparation.
    @MainActor
    init(walk: HikeWalk, line: ShownLine, trail: WalkSummaryTrail?) {
        guard walk.hike != nil else {
            self = .bar
            return
        }
        guard let trail, trail.key == WalkSummaryRouteKey(walk: walk, line: line) else {
            // A line that landed with no points has nothing coming.
            self = line.current?.route.isEmpty == true ? .bar : .pending
            return
        }
        guard ElevationChartView.draws(trail.profile) else {
            self = .bar
            return
        }
        self = .profile(trail.profile, trail.chartCoverage(of: walk, on: line))
    }
}
