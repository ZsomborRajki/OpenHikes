//
//  WalkSummaryTrail.swift
//  OpenHikes
//
//  The trail a walk's summary is drawn along (``WalkSummaryView``): its line,
//  its profile, and whether it is still the line the walk was walked along.
//  Only then may the walk's stretches be drawn, on the graph and on the map.
//

import CoreLocation
import OpenHikesData
import SwiftUI

/// What a walk summary's `.task(id:)` is keyed on. The route itself rather
/// than a digest, which would walk the whole line on every body pass:
/// `Array`'s `==` compares storage first, and ``ShownLine`` keeps the same
/// storage until a new line lands.
nonisolated struct WalkSummaryRouteKey: Equatable, Sendable {
    let walkID: UUID
    let route: [RouteCoordinate]

    @MainActor
    init(walk: HikeWalk, line: ShownLine) {
        walkID = walk.id
        route = line.current?.route ?? []
    }
}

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

    /// The prepared line must be the one on screen as well as the walk's own: a
    /// new line can land before SwiftUI restarts its preparation task.
    @MainActor
    func matches(_ walk: HikeWalk, on line: ShownLine) -> Bool {
        key == WalkSummaryRouteKey(walk: walk, line: line) && walk.isAlong(revision: revision)
    }

    /// The profile the walk's figures may be read from, or `nil` once the trail
    /// is not the one that was walked.
    @MainActor
    func walkedProfile(of walk: HikeWalk, on line: ShownLine) -> RouteProfile? {
        matches(walk, on: line) ? profile : nil
    }

    /// Throws when an edit lands during the calculation, as when the summary
    /// goes: neither may draw the old geometry. ``ShownLine/isSettled`` hears
    /// an edit at once, before the screen's own line moves.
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
    /// The walk's stretches, or none once the trail is not the one it was
    /// walked along: its meters say nothing about this line.
    @MainActor
    func chartCoverage(of walk: HikeWalk, on line: ShownLine) -> ElevationChartCoverage {
        ElevationChartCoverage(ranges: matches(walk, on: line) ? walk.coverage.ranges : [])
    }

    /// Where the graph's tracker stands as the summary opens: the furthest
    /// point the walk reached, or the trailhead for a trail that has changed
    /// since.
    @MainActor
    func trackerStart(of walk: HikeWalk, on line: ShownLine) -> Double {
        guard matches(walk, on: line) else { return 0 }
        return min(max(walk.furthestDistanceMeters, 0), profile.totalDistanceMeters)
    }
}

/// What drawing a summary's stretches is keyed on. The walk's half as well as
/// the line's: over iCloud an edited line can land before its walk, and
/// nothing is drawn until the walk catches up.
nonisolated struct WalkSummaryStretchKey: Equatable, Sendable {
    /// `nil` until the trail is prepared from the line on screen.
    let trailRevision: String?
    /// See ``WalkSummaryTrail/matches(_:on:)``. Decided by the line and not its
    /// length: a reversed route is as long as it was.
    let isAlongTrail: Bool
    /// Nothing is drawn while the line is owed, and the same line read again
    /// moves nothing else here.
    let isOwed: Bool
    /// In meters from the start of the route.
    let ranges: [ClosedRange<Double>]

    var canDraw: Bool { isAlongTrail && !isOwed && !ranges.isEmpty }

    /// - Parameter trail: may be an earlier line's, for the moment between an
    ///   edit and the next preparation.
    @MainActor
    init(walk: HikeWalk, line: ShownLine, trail: WalkSummaryTrail?) {
        let prepared = trail.flatMap { $0.key == WalkSummaryRouteKey(walk: walk, line: line) ? $0 : nil }
        trailRevision = prepared?.revision
        isAlongTrail = prepared?.matches(walk, on: line) ?? false
        isOwed = prepared != nil && line.isOwed
        ranges = walk.coverage.ranges
    }
}

/// The map's pin for as long as a walk's summary has it. The hike's own
/// screen and a photograph place the same pin, so the summary remembers the
/// one it asked for and takes only that away.
final class WalkSummaryPin {
    /// The pin this summary asked for last, as ``RouteHighlight`` names it.
    private var placedAt: Int?

    func move(_ highlight: RouteHighlight, to coordinate: CLLocationCoordinate2D?) {
        placedAt = highlight.move(to: coordinate)
    }

    /// Leaves a pin another screen has asked for since.
    func release(_ highlight: RouteHighlight) {
        highlight.clear(placedAt: placedAt)
        placedAt = nil
    }
}

extension ElevationGraph {
    /// What a walk's summary leads with. `trail` may be an earlier line's.
    @MainActor
    init(walk: HikeWalk, line: ShownLine, trail: WalkSummaryTrail?) {
        guard walk.hike != nil else {
            self = .absent
            return
        }
        guard let trail, trail.key == WalkSummaryRouteKey(walk: walk, line: line) else {
            // A line that landed with no points has nothing coming.
            self = line.current?.route.isEmpty == true ? .absent : .pending
            return
        }
        self.init(trail.profile, coverage: trail.chartCoverage(of: walk, on: line))
    }
}
