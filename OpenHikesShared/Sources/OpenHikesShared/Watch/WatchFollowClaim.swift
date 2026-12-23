//
//  WatchFollowClaim.swift
//  OpenHikesShared
//
//  Whether a trail map is asking for the watch's live position, and what that
//  asks of the one location receiver.
//
//  The receiver has two owners. A recording has it from Start to Stop; a map
//  has it only while it is on screen. So:
//
//  - A map's claim goes when the map does, whatever is recording, or Stop would
//    start the receiver for a map that has gone.
//  - A map drops only its own claim: the next map can appear before this one
//    has left.
//  - The claim names its trail. Nothing starts until the watch holds that one.
//  - A map still pushed when the app goes to the background gets no
//    `onDisappear`, so the claim hears the app leave and come back too.
//    `.inactive` is neither: a lowered wrist keeps the feed.
//
//  A feed that comes back after a gap is a ``FeedChange/restart``: the hiker
//  walked on unmatched, and on a trail that comes back along itself the last
//  position would hold the next fix to the wrong leg. The gaps are the app's
//  time off screen, the time with no map open, and a pause the recording ended
//  in. A map that takes over from one showing the same trail had none.
//

import Foundation

public struct WatchFollowClaim: Equatable, Sendable {
    public enum FeedChange: Equatable, Sendable {
        case start
        /// Start it after a gap in which nothing was matched. Where the last
        /// fix put the hiker is let go first.
        case restart
        case stop
        /// Leave it as it is, which under a recording means to the recording.
        case unchanged
    }

    /// The trail screen asking for live position, if any. Remembered, because
    /// the screen, the trail and the end of a recording arrive in any order.
    private(set) var claimant: UUID?

    /// The trail ``claimant`` asked for.
    private(set) var claimedHikeID: UUID?

    /// Whether the app is on screen. A claim kept while it is not starts
    /// nothing.
    private(set) var isAppOnScreen: Bool

    var isClaimed: Bool { claimant != nil }

    public init() {
        claimant = nil
        claimedHikeID = nil
        isAppOnScreen = true
    }

    /// A trail screen came on screen, and holds the claim from now on. A feed
    /// running for the screen it replaced is stopped when this one shows
    /// another trail.
    ///
    /// - Parameters:
    ///   - screen: the screen, the same for its whole time on screen.
    ///   - hikeID: the trail the screen shows.
    ///   - held: the trail the watch holds and can match fixes against, if any.
    ///   - recording: whether a recording owns the receiver.
    public mutating func screenAppeared(
        _ screen: UUID,
        asking hikeID: UUID,
        holding held: UUID?,
        recording: Bool
    ) -> FeedChange {
        // Read before this screen takes the claim.
        let isFeedingThisTrail = isClaimed && claimedHikeID == hikeID
        claimant = screen
        claimedHikeID = hikeID
        guard !recording, isAppOnScreen else { return .unchanged }
        guard held == hikeID else { return .stop }
        return isFeedingThisTrail ? .start : .restart
    }

    /// A trail screen left, and its claim goes whatever is recording.
    public mutating func screenLeft(_ screen: UUID, recording: Bool) -> FeedChange {
        guard claimant == screen else { return .unchanged }
        claimant = nil
        claimedHikeID = nil
        return recording ? .unchanged : .stop
    }

    /// The trail the watch holds changed, which a screen that opened without
    /// its own is waiting for.
    public func trailArrived(holding held: UUID?, recording: Bool) -> FeedChange {
        guard isClaimed, !recording, isAppOnScreen else { return .unchanged }
        return held == claimedHikeID ? .start : .stop
    }

    /// A recording stopped and took the receiver down with it. A hiker's own
    /// Stop is on the Record tab, which takes the map off screen, so this finds
    /// a map asking only when a workout session failed under it.
    ///
    /// - Parameter whilePaused: whether the recording was paused when it
    ///   stopped. One stopped while it ran is no gap: at a trailhead both ends
    ///   of the trail share, only its last fix can say which end the hiker is
    ///   at.
    public func recordingStopped(holding held: UUID?, whilePaused: Bool) -> FeedChange {
        guard isClaimed, isAppOnScreen, held == claimedHikeID else { return .unchanged }
        return whilePaused ? .restart : .start
    }

    /// The app went to the background, with a map perhaps still pushed. The
    /// claim stays, for the map to have back.
    public mutating func appLeftScreen(recording: Bool) -> FeedChange {
        guard isAppOnScreen else { return .unchanged }
        isAppOnScreen = false
        return recording ? .unchanged : .stop
    }

    /// The app came back on screen. Leaving stopped the feed, or a recording
    /// that ended meanwhile took it down, so there is nothing here to stop.
    public mutating func appReturned(holding held: UUID?, recording: Bool) -> FeedChange {
        guard !isAppOnScreen else { return .unchanged }
        isAppOnScreen = true
        return isClaimed && !recording && held == claimedHikeID ? .restart : .unchanged
    }

    /// Whether `held` is a trail the hiker is following, and so one whose
    /// junctions the watch taps for. The trail held is whichever was opened
    /// last, kept across launches, and a walk recorded along no trail must not
    /// be told to turn at its forks.
    ///
    /// - Parameter recordingAlong: the trail the running recording was started
    ///   along, if any.
    public func follows(_ held: UUID?, recordingAlong: UUID?) -> Bool {
        guard let held else { return false }
        return held == claimedHikeID || held == recordingAlong
    }
}
