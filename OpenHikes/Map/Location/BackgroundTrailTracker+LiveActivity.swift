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
                attributes: .following(from: snapshot),
                state: .init(following: snapshot)
            )
        )
    }

    /// Takes a followed trail off the Lock Screen, one left behind by an earlier
    /// launch included: at once, unless a walk that ended passes its closing
    /// figures and how long they stay. An unowned panel always goes at once.
    func endFollowActivity(
        hikeID: UUID?,
        onlyThisHike: Bool = false,
        finalState: HikeActivityAttributes.ContentState? = nil,
        dismissAfter: TimeInterval? = nil
    ) {
        guard let liveActivityController else { return }
        // Before the guard below: a refused follow has no active subject.
        liveActivityController.forgetRefusedFollow(hikeID: hikeID)
        guard let active = liveActivityController.activeSubject, !active.isRecording else {
            if onlyThisHike, let hikeID {
                liveActivityController.endUnowned(.followingHike(hikeID))
            } else {
                endEarlierFollowActivity()
            }
            return
        }
        guard hikeID == nil || active.hikeID == hikeID else { return }
        liveActivityController.end(
            subject: active,
            finalState: finalState,
            dismissAfter: dismissAfter
        )
    }

    /// Takes down a follow this process does not hold, but not a walk that goes
    /// on, whose next matched fix adopts its panel.
    ///
    /// Nothing while the launch has yet to read its walk, which any of them may
    /// be. The next follow to start takes down what this leaves.
    private func endEarlierFollowActivity() {
        guard walkSession?.owesLaunchRestore != true else { return }
        liveActivityController?.endUnowned(walkedHikeID.map(HikeActivityKind.followingOther) ?? .following)
    }
}
