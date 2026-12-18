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

/// What the stretches a summary has on the map are drawn from, and so what
/// drawing them is keyed on.
///
/// The walk's half as well as the line's. *Edit Route* rewrites a
/// recording's walk with its line, and over iCloud the line can land
/// first: the walk is then not along it, and nothing is drawn. Keyed on the
/// line alone, the stretches stayed off the map when the walk caught up,
/// under a graph that had its colours and a *Show on Map* that was live.
nonisolated struct WalkSummaryStretchKey: Equatable, Sendable {
    /// The prepared trail's line, by its revision. `nil` until the trail is
    /// prepared from the line on screen.
    let trailRevision: String?
    /// Whether the trail on screen is still the one the walk was walked
    /// along — see ``WalkSummaryTrail/matches(_:on:)``. The stretches are
    /// measured in metres from the start of *that* route, so a route
    /// re-imported or edited since would draw them against the wrong
    /// geometry, and the line, not its length, is what says so: a reversed
    /// route is as long as it was.
    let isAlongTrail: Bool
    /// What the walk covered, in metres from the start of the route.
    let ranges: [ClosedRange<Double>]

    /// - Parameter trail: The trail the summary has prepared, which may be
    ///   an earlier line's for the moment between an edit and the next
    ///   preparation.
    @MainActor
    init(walk: HikeWalk, line: ShownLine, trail: WalkSummaryTrail?) {
        let prepared = trail.flatMap { $0.key == WalkSummaryRouteKey(walk: walk, line: line) ? $0 : nil }
        trailRevision = prepared?.revision
        isAlongTrail = prepared?.matches(walk, on: line) ?? false
        ranges = walk.coverage.ranges
    }
}

/// The map's pin for as long as a walk's summary has it.
///
/// The summary stands the pin under its graph's tracker, and a touch on the
/// graph moves it, on a map the summary shares: the hike's own screen places
/// the same pin, and so does a photograph. So the summary remembers the pin
/// it asked for last, and takes that one with it when it leaves. It used to
/// leave it: back in the library's history, the tracker's dot stood on a map
/// with no graph to say what it was.
final class WalkSummaryPin {
    /// Non-isolated for the reason ``RouteHighlight``'s is.
    nonisolated deinit { /* intentionally empty */ }

    /// The pin this summary asked for last, as ``RouteHighlight`` names it.
    private var placedAt: Int?

    /// Moves the map's pin, or takes it off with `nil`, as the summary's.
    func move(_ highlight: RouteHighlight, to coordinate: CLLocationCoordinate2D?) {
        placedAt = highlight.move(to: coordinate)
    }

    /// Takes the summary's pin off the map, and leaves one another screen
    /// has asked for since — see ``RouteHighlight/clear(placedAt:)``.
    func release(_ highlight: RouteHighlight) {
        highlight.clear(placedAt: placedAt)
        placedAt = nil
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
