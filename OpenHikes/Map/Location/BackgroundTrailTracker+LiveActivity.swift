//
//  BackgroundTrailTracker+LiveActivity.swift
//  OpenHikes
//
//  The Lock Screen half of following a trail. Precedence and rates are
//  `HikeLiveActivityController`'s.
//

import Foundation
import OpenHikesShared

extension BackgroundTrailTracker {
    // MARK: Live Activity

    /// Puts the payload the widget just received on the Lock Screen. Called
    /// after the one write both feeds pass through, so the activity stays true
    /// with the phone locked, and keeps to the widget's rate.
    ///
    /// A snapshot with no live fix updates a running activity and never starts
    /// one: opening a trail to look at it is not following it.
    ///
    /// Nor does a fix along a trail whose walk has just ended, which would put
    /// a second panel beside the walk's closing figures. Only the start is
    /// refused: a running activity still takes the fix published ahead of a
    /// queued end.
    func publishFollowActivity(_ snapshot: SharedTrailSnapshot) {
        guard let liveActivityController else { return }
        let subject = HikeActivityAttributes.Subject.following(hikeID: snapshot.hikeID)
        let isRunning = liveActivityController.activeSubject == subject
        guard isRunning || snapshot.liveFix != nil else { return }
        guard isRunning || walkSession?.hasEndedWalk(hikeID: snapshot.hikeID) != true else { return }
        liveActivityController.update(
            HikeActivityRequest(
                attributes: .following(from: snapshot, startedAt: clock()),
                state: .init(following: snapshot)
            )
        )
    }

    /// Takes a followed trail off the Lock Screen: at once, unless a walk that
    /// ended passes its closing figures and how long they stay.
    func endFollowActivity(
        hikeID: UUID?,
        finalState: HikeActivityAttributes.ContentState? = nil,
        dismissAfter: TimeInterval? = nil
    ) {
        guard let liveActivityController else { return }
        // Before the guard below: a refused follow has no active subject.
        liveActivityController.forgetRefusedFollow(hikeID: hikeID)
        guard let active = liveActivityController.activeSubject,
              !active.isRecording,
              hikeID == nil || active.hikeID == hikeID
        else { return }
        liveActivityController.end(
            subject: active,
            finalState: finalState,
            dismissAfter: dismissAfter
        )
    }
}
