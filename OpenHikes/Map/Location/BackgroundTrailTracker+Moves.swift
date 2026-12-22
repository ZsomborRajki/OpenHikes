//
//  BackgroundTrailTracker+Moves.swift
//  OpenHikes
//
//  The moves the map's location hands over, and which fixes are worth
//  matching now that two feeds can report one move.
//
//  Background Trail Tracking is off unless the hiker turns it on, and
//  without it nothing else moves a walk on while the app is open anywhere
//  but on the walked hike's screen. So each ``LocationManager/lastMove`` is
//  matched here as a significant change is.
//

import CoreLocation
import Foundation
import OpenHikesData

extension BackgroundTrailTracker {
    /// Who reported a fix.
    enum FixSource {
        case mapLocation
        case significantChange
    }

    /// A fix that was matched, and against which hike.
    struct MatchedFix {
        let hikeID: UUID
        let location: CLLocation
        let source: FixSource
    }

    /// A hike's screen matching every fix itself, and whether it is doing so
    /// now: its follow loop runs with Follow off too, and matches nothing.
    struct ScreenFeed {
        let hikeID: UUID
        let isMatching: () -> Bool
    }

    /// Within this of a fix the other feed has just reported, a fix is the
    /// same move. More for fixes too uncertain to tell apart at that.
    private static let sameMoveMeters: CLLocationDistance = 100

    /// The hiker has moved appreciably with the app in front.
    func hikerMoved(to location: CLLocation) {
        handleBackgroundFix(location, from: .mapLocation)
    }

    /// Runs `follow`, the follow loop of `hikeID`'s screen, leaving the map's
    /// moves to it for as long as it matches fixes. It takes every fix the
    /// moves are picked from, so one matched here as well could only put the
    /// walk on another leg of the route than the one the screen follows.
    func whileScreenFollows(
        _ hikeID: UUID,
        isMatching: @escaping () -> Bool,
        _ follow: () async -> Void
    ) async {
        // By token: a restarted loop begins before the one it replaces ends.
        let token = UUID()
        screenFeeds[token] = ScreenFeed(hikeID: hikeID, isMatching: isMatching)
        defer { screenFeeds[token] = nil }
        await follow()
    }

    /// Whether a fix from `source` is one `hikeID`'s screen has already.
    func leavesToScreen(_ source: FixSource, hikeID: UUID) -> Bool {
        source == .mapLocation && screenFeeds.values.contains { $0.hikeID == hikeID && $0.isMatching() }
    }

    /// Whether `location` is good enough to match at all. Significant-change
    /// delivery can include stale cached fixes on relaunch, and matching
    /// requires uncertainty no wider than the same route tolerance used by
    /// foreground tracking.
    func isMatchable(_ location: CLLocation) -> Bool {
        LocationFixPolicy.accepts(
            location,
            maximumAge: LocationFixPolicy.backgroundMaximumAge,
            maximumHorizontalAccuracy: RouteProfile.followMatchThresholdMeters,
            now: clock()
        )
    }

    /// Whether to match `location`, and if so, that it is now the last one.
    ///
    /// Asked before the match, because everything after it but the walk's
    /// own record believes any fix: an older one would move the continuity
    /// reference, the off-trail dwell and the widget back, and one move
    /// reported twice would count as two steps of a walk setting off and cost
    /// the widget two reloads.
    func takes(_ location: CLLocation, from source: FixSource, for hikeID: UUID) -> Bool {
        guard !leavesToScreen(source, hikeID: hikeID) else { return false }
        if let last = lastMatchedFix, last.hikeID == hikeID {
            let elapsed = location.timestamp.timeIntervalSince(last.location.timestamp)
            guard elapsed > 0 else { return false }
            let involvesTheMap = source == .mapLocation || last.source == .mapLocation
            let reach = max(Self.sameMoveMeters, location.horizontalAccuracy + last.location.horizontalAccuracy)
            if involvesTheMap, elapsed < LocationManager.moveInterval,
               location.distance(from: last.location) <= reach { return false }
        }
        lastMatchedFix = MatchedFix(hikeID: hikeID, location: location, source: source)
        return true
    }
}
