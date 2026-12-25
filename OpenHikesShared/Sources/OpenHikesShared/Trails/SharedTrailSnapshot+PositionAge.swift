//
//  SharedTrailSnapshot+PositionAge.swift
//  OpenHikesShared
//
//  How long a widget goes on saying where the hiker is after the last fix, and
//  what it still says from then on.
//

import Foundation

public extension SharedTrailSnapshot {
    /// How old the last word of a followed trail may get before nothing stands by
    /// it any more: the widgets take the hiker off the trail, and the Live
    /// Activity says since when it has not been updated.
    /// `HikeLiveActivityController` has the reason for the figure.
    static let positionMaximumAge: TimeInterval = 30 * 60

    /// When a widget stops saying where the hiker is, or `nil` with nothing to
    /// take back. Off the trail a walk has no fix, and what it says of the way
    /// ahead is as old as its last match.
    var positionExpiresAt: Date? {
        let isAhead = walk?.state == .active && (walk?.secondsLeft != nil || walk?.ascentLeftMeters != nil)
        guard liveFix != nil || isAhead else { return nil }
        return (liveFix?.timestamp ?? walk?.matchedAt ?? updatedAt).addingTimeInterval(Self.positionMaximumAge)
    }

    /// This payload as a widget drawn at `date` may state it: once the position
    /// is too old, as if no fix had come.
    ///
    /// What a walk has covered stays. The way ahead of an active one goes with
    /// the position it is measured from, and that of a paused one stands until it
    /// is resumed.
    func droppingOldPosition(at date: Date) -> Self {
        guard let positionExpiresAt, positionExpiresAt <= date else { return self }
        var later = self
        later.liveFix = nil
        if walk?.state == .active {
            later.walk?.secondsLeft = nil
            later.walk?.metersLeft = nil
            later.walk?.ascentLeftMeters = nil
        }
        return later
    }
}
