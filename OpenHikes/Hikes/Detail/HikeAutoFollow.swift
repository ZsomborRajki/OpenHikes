//
//  HikeAutoFollow.swift
//  OpenHikes
//
//  How ``HikeDetailView`` follows the hiker along its line.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData

/// The graph's positions, in a reference type, so that a fix moves the graph's
/// marks (``ElevationChartMarks``), what it speaks
/// (``ElevationChartSpokenPosition``) and ``TrailProgressView``, and nothing
/// above them. ``HikeDetailView`` touches these from event handlers alone,
/// never from its body.
@Observable
final class TrackerState {
    /// Metres from the start. Follows the finger while scrubbing, and stays
    /// where it is left.
    var trackerDistance: Double = 0
    /// The live fix along the route, or `nil` with no match. Moved with
    /// ``liveMatch``, through ``showLiveMatch(at:on:)`` and
    /// ``clearLiveMatch()``.
    var liveTrackerDistance: Double?
    /// The same match with the point it fell on, where a photo or a place
    /// added now is pinned: see ``PhotoTrailAnchor``.
    ///
    /// Not read back from the distance: a pause adds none, so the fix before
    /// it stands at the same distance, and can be a drive away. Ignored by
    /// Observation, because it is read only at the tap.
    @ObservationIgnored private(set) var liveMatch: PhotoTrailAnchor.LiveMatch?
    /// Whether a live match stands. Written only when the answer changes, so
    /// ``HikeProgressCard`` is not drawn again by every fix.
    private(set) var isOnTrail = false

    func showLiveMatch(at distance: Double, on coordinate: CLLocationCoordinate2D) {
        liveMatch = (distance, coordinate)
        if !isOnTrail { isOnTrail = true }
        // Observation drops a same-value write of a `Double?` by itself
        // (`RenderIsolationTests+Observation.swift`), so this guard changes
        // nothing.
        if liveTrackerDistance != distance { liveTrackerDistance = distance }
    }

    func clearLiveMatch() {
        liveMatch = nil
        if isOnTrail { isOnTrail = false }
        if liveTrackerDistance != nil { liveTrackerDistance = nil }
    }
}

/// Matching history, held by reference so its writes, one a fix, invalidate no
/// body.
final class FollowState {
    /// Apart from the tracker: a scrub must not choose the leg the next fix is
    /// matched onto. `nil` lets the first fix seed it.
    var anchor: FollowAnchor?
    var search = OffRouteSearchPolicy()
}

/// Where the last fix matched along the route, which decides the leg of the
/// next where a trail retraces itself.
struct FollowAnchor: Equatable {
    /// In metres along the route.
    var distance: Double
    /// Whether a course settled that match. `false` while it rests on
    /// ``RouteProfile/nearestPoint(to:near:heading:headingOverridesReference:scope:)``'s
    /// assumption that a hike starts at its start, which is wrong for a hiker
    /// who opens the app standing still on the way back.
    var isCourseConfirmed: Bool
    /// Fixes in a row whose course picked another leg than continuity did. A
    /// hiker who has turned round keeps producing them, one who looked back
    /// does not.
    var contraryFixes = 0
    /// A UI event can ask about the cached fix again, and only a newer one is
    /// new evidence.
    private var lastFixTimestamp: Date?

    /// How many it takes for the course to win.
    static let contraryFixesToSwitch = 3

    /// The distance to match a fix with `course` against, or `nil` to work the
    /// leg out from scratch.
    ///
    /// An unconfirmed anchor yields to the first fix that has a course,
    /// because it is only an assumption. That happens at most once:
    /// ``matched(at:course:from:contraryFixes:)`` confirms it.
    static func tieBreak(_ anchor: Self?, course: CLLocationDirection?) -> Double? {
        guard let anchor else { return nil }
        if !anchor.isCourseConfirmed, course != nil { return nil }
        return anchor.distance
    }

    /// Matches one fix and carries its evidence into the next anchor. An
    /// unusable or off-trail fix breaks the run and keeps the anchor.
    ///
    /// Continuity settles the leg, so noise cannot flip a hiker between two.
    /// But at the turn of a retraced trail both legs are as near, and
    /// continuity would hold them on the outbound one all the way home. So a
    /// confirmed anchor asks the course too, which wins after
    /// ``contraryFixesToSwitch`` fixes in a row.
    static func advance(
        _ anchor: inout Self?,
        on profile: RouteProfile,
        to fix: RouteFix?,
        scope: RouteProfile.SearchScope
    ) -> (distanceAlongRoute: Double, offRouteMeters: Double, coordinate: CLLocationCoordinate2D)? {
        guard let fix else {
            anchor?.contraryFixes = 0
            return nil
        }
        let steady = profile.nearestPoint(
            to: fix.coordinate,
            near: tieBreak(anchor, course: fix.course),
            heading: fix.course,
            scope: scope
        )
        guard let steady,
              steady.offRouteMeters <= RouteProfile.followMatchThresholdMeters else {
            anchor?.contraryFixes = 0
            return steady
        }
        if let previousTimestamp = anchor?.lastFixTimestamp, fix.timestamp <= previousTimestamp {
            return steady
        }

        var match = steady
        var count = 0
        if let previous = anchor, previous.isCourseConfirmed, let course = fix.course {
            let opinion = profile.nearestPoint(
                to: fix.coordinate,
                near: previous.distance,
                heading: course,
                headingOverridesReference: true,
                scope: scope
            )
            if let opinion,
               opinion.offRouteMeters <= RouteProfile.followMatchThresholdMeters,
               abs(opinion.distanceAlongRoute - steady.distanceAlongRoute) > contraryDistanceMeters {
                count = previous.contraryFixes + 1
                if count >= contraryFixesToSwitch {
                    match = opinion
                    count = 0
                }
            }
        }
        var next = matched(at: match.distanceAlongRoute, course: fix.course, from: anchor, contraryFixes: count)
        next.lastFixTimestamp = fix.timestamp
        anchor = next
        return match
    }

    /// How far apart two answers are to be different legs. On one leg they
    /// differ by metres of noise.
    private static let contraryDistanceMeters = 5.0

    /// Once confirmed it stays so: a later fix with no course does not start
    /// the seeding over.
    static func matched(
        at distance: Double,
        course: CLLocationDirection?,
        from previous: Self?,
        contraryFixes: Int = 0
    ) -> Self {
        Self(
            distance: distance,
            isCourseConfirmed: previous?.isCourseConfirmed == true || course != nil,
            contraryFixes: contraryFixes
        )
    }
}

/// How much of the route each fix is searched against.
///
/// A fix with nothing on-route in the window around the last match falls back
/// to the whole route, and a hiker off the trail sends one every second. So
/// once that has come up empty it waits ``rearmIntervalFixes`` fixes, which
/// still finds one who rejoined elsewhere within half a minute.
struct OffRouteSearchPolicy: Equatable {
    /// About half a minute, at one fix a second.
    static let rearmIntervalFixes = 30

    /// Since the last whole-route scan came up empty, or `nil` when the next
    /// fix should search the whole route.
    private var fixesSinceEmptyWholeRouteSearch: Int?

    var scope: RouteProfile.SearchScope {
        fixesSinceEmptyWholeRouteSearch == nil ? .wholeRoute : .continuityWindow
    }

    /// `scope` is the one the fix was searched with.
    mutating func record(matched: Bool, scope: RouteProfile.SearchScope) {
        guard !matched else {
            fixesSinceEmptyWholeRouteSearch = nil
            return
        }
        switch scope {
        case .wholeRoute: fixesSinceEmptyWholeRouteSearch = 0
        case .continuityWindow:
            let elapsed = (fixesSinceEmptyWholeRouteSearch ?? 0) + 1
            fixesSinceEmptyWholeRouteSearch =
                elapsed < Self.rearmIntervalFixes ? elapsed : nil
        }
    }
}

enum FollowHighlightUpdate {
    case clear
    case move(CLLocationCoordinate2D)
    case unchanged
}

enum FollowInteractionPolicy {
    static func highlightUpdate(
        autoFollowEnabled: Bool,
        isScrubbing: Bool,
        profile: RouteProfile?,
        trackerDistance: Double
    ) -> FollowHighlightUpdate {
        guard !isScrubbing else { return .unchanged }
        if autoFollowEnabled { return .clear }
        guard let coordinate = profile?.coordinate(
            atDistance: trackerDistance
        ) else { return .unchanged }
        return .move(coordinate)
    }
}
