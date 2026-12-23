//
//  WatchFollowState.swift
//  OpenHikesWatch
//
//  Where the hiker is on the trail they are following, held apart for the
//  reason ``WatchRecordingStats`` is.
//

import Observation
import OpenHikesShared

@MainActor
@Observable
final class WatchFollowState {
    /// The last match, or `nil` before the first fix, which the screen says as
    /// such.
    private(set) var position: WatchRouteTracker.Position?

    func update(_ position: WatchRouteTracker.Position) {
        self.position = position
    }

    func clear() {
        position = nil
    }
}
