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

    /// Takes a followed trail off the Lock Screen, one left behind by an earlier
    /// launch included: at once, unless a walk that ended passes its closing
    /// figures and how long they stay. An unowned panel always goes at once.
    func endFollowActivity(
        hikeID: UUID?,
        finalState: HikeActivityAttributes.ContentState? = nil,
        dismissAfter: TimeInterval? = nil
    ) {
        guard let liveActivityController else { return }
        // Before the guard below: a refused follow has no active subject.
        liveActivityController.forgetRefusedFollow(hikeID: hikeID)
        guard let active = liveActivityController.activeSubject, !active.isRecording else {
            if !mayShowAnotherWalk(than: hikeID) { liveActivityController.endUnowned(.following) }
            return
        }
        guard hikeID == nil || active.hikeID == hikeID else { return }
        liveActivityController.end(
            subject: active,
            finalState: finalState,
            dismissAfter: dismissAfter
        )
    }

    /// Whether a panel this process does not hold may be that of a walk that
    /// goes on: one along another trail than `hikeID`, or one the launch could
    /// not read yet. The walk's next matched fix adopts it.
    private func mayShowAnotherWalk(than hikeID: UUID?) -> Bool {
        if walkSession?.owesLaunchRestore == true { return true }
        return walkedHikeID != nil && walkedHikeID != hikeID
    }
}
