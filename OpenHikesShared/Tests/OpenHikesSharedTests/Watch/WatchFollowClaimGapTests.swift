//
//  WatchFollowClaimGapTests.swift
//  OpenHikesSharedTests
//
//  The feed coming back after the two gaps the app's return to the screen
//  (#1054) left alone: a map opened when none was showing its trail, and a
//  recording stopped while paused. Nothing was matched in either, so the
//  position is let go, as a return lets it go. A map that takes over from
//  another one showing the same trail had no gap, and keeps it.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Watch follow claim: after a gap")
struct WatchFollowClaimGapTests {
    private let map = UUID()
    private let trail = UUID()

    @Test("A map opened again after none was open lets go of the position")
    func reopenedMapRestarts() {
        var claim = WatchFollowClaim()
        _ = claim.screenAppeared(map, asking: trail, holding: trail, recording: false)
        #expect(claim.screenLeft(map, recording: false) == .stop)

        #expect(claim.screenAppeared(UUID(), asking: trail, holding: trail, recording: false) == .restart)
    }

    @Test("A map that takes over from one showing the same trail keeps the feed as it stands")
    func mapTakingOverKeepsThePosition() {
        var claim = WatchFollowClaim()
        let next = UUID()
        _ = claim.screenAppeared(map, asking: trail, holding: trail, recording: false)

        // The next map arrives before this one's `onDisappear`.
        #expect(claim.screenAppeared(next, asking: trail, holding: trail, recording: false) == .start)
        #expect(claim.screenLeft(map, recording: false) == .unchanged)
    }

    @Test("A map still open when a paused recording stops gets its feed back as a restart")
    func stopWhilePausedRestarts() {
        var claim = WatchFollowClaim()
        _ = claim.screenAppeared(map, asking: trail, holding: trail, recording: true)

        #expect(claim.recordingStopped(holding: trail, whilePaused: true) == .restart)
        #expect(claim.recordingStopped(holding: trail, whilePaused: false) == .start)
    }

    @Test("A paused recording stopping starts nothing with no map asking, or off screen")
    func stopWhilePausedWithNothingAskingStartsNothing() {
        var gone = WatchFollowClaim()
        _ = gone.screenAppeared(map, asking: trail, holding: trail, recording: true)
        _ = gone.screenLeft(map, recording: true)
        var offScreen = WatchFollowClaim()
        _ = offScreen.screenAppeared(map, asking: trail, holding: trail, recording: true)
        _ = offScreen.appLeftScreen(recording: true)

        #expect(gone.recordingStopped(holding: trail, whilePaused: true) == .unchanged)
        #expect(offScreen.recordingStopped(holding: trail, whilePaused: true) == .unchanged)
    }

    /// Stop is on the Record tab, and swiping to it takes the map off screen,
    /// so the map a hiker swipes back to after Stop restarts — see
    /// `WatchFollowClaim`'s header.
    @Test("The map swiped back to after a Stop restarts the feed")
    func mapAfterStopRestarts() {
        var claim = WatchFollowClaim()
        _ = claim.screenAppeared(map, asking: trail, holding: trail, recording: false)

        // To the Record tab for Stop, and back to the map.
        _ = claim.screenLeft(map, recording: true)
        #expect(claim.recordingStopped(holding: trail, whilePaused: false) == .unchanged)
        #expect(claim.screenAppeared(map, asking: trail, holding: trail, recording: false) == .restart)
    }
}
