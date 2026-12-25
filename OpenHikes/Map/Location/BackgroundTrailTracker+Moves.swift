//
//  BackgroundTrailTracker+Moves.swift
//  OpenHikes
//
//  A move can arrive from the map, the junction warnings or a significant
//  change. Match it once, leaving it to the hike's screen while that screen
//  has a feed of its own.
//

import CoreLocation
import Foundation
import OpenHikesData

extension BackgroundTrailTracker {
    enum FixSource: Equatable {
        case mapLocation
        case junction(WalkIdentity, boundary: Bool)
        case significantChange

        var needsLastFix: Bool {
            if case let .junction(_, boundary) = self { return boundary }
            return false
        }
    }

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

    /// A walk may pause or end, or a screen take up the matching, while a
    /// fix waits behind an earlier one.
    func canUse(_ source: FixSource, for hikeID: UUID, at timestamp: Date) -> Bool {
        if case let .junction(identity, _) = source {
            guard identity.hikeID == hikeID, walkSession?.walkIdentity == identity,
                  let record = walkSession?.record, record.phase == .following,
                  timestamp >= record.lastActivityAt else { return false }
        }
        return !leavesToScreen(source, hikeID: hikeID)
    }

    func leavesToScreen(_ source: FixSource, hikeID: UUID) -> Bool {
        source != .significantChange && screenFeeds.values.contains { $0.hikeID == hikeID && $0.isMatching() }
    }

    /// Whether `location` is good enough to match. Significant-change delivery
    /// can hand a relaunch a stale cached fix.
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
    /// Asked before the match: an older fix would move the continuity
    /// reference, the off-trail dwell and the widget back, and one move
    /// reported twice would count as two steps of a walk setting off.
    func takes(_ location: CLLocation, from source: FixSource, for hikeID: UUID) -> Bool {
        guard canUse(source, for: hikeID, at: location.timestamp) else { return false }
        if let last = lastMatchedFix, last.hikeID == hikeID {
            let elapsed = location.timestamp.timeIntervalSince(last.location.timestamp)
            guard elapsed > 0 else { return false }
            let isMove = source != .significantChange || last.source != .significantChange
            let reach = max(Self.sameMoveMeters, location.horizontalAccuracy + last.location.horizontalAccuracy)
            if isMove, !source.needsLastFix, elapsed < LocationManager.moveInterval,
               location.distance(from: last.location) <= reach { return false }
        }
        lastMatchedFix = MatchedFix(hikeID: hikeID, location: location, source: source)
        return true
    }
}
