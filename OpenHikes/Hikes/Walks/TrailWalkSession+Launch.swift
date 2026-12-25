//
//  TrailWalkSession+Launch.swift
//  OpenHikes
//
//  What the launch-time restore does with the walked hike's fetch: see
//  ``TrailWalkSession/restoreAtLaunch(now:passingOver:)``.
//
//  A failed read leaves the restore owed. A confirmed absence lets the
//  search go on to the next walk.
//
//  Nor may a new walk be written over one this launch could not read. So a
//  restore whose read threw stays owed, and every way a walk starts settles
//  it first: tried again, and refused while it still throws. A recording is not
//  refused, because it is the one that would be lost: the walk is then left as
//  it is until nothing records.
//

import Foundation
import OpenHikesData
import os
import SwiftData

extension TrailWalkSession {
    private static let launchLogger = Logger(subsystem: "OpenHikes", category: "TrailWalk")

    /// `nil` for a hike that is missing, and for one that could not be read,
    /// which leaves the restore owed.
    func walkedHikeAtLaunch(_ id: UUID) -> Hike? {
        do {
            return try fetchWalkedHike(context, id)
        } catch {
            Self.launchLogger.error(
                "Left the open walk as found, its hike unreadable: \(error.localizedDescription, privacy: .public)"
            )
            owesLaunchRestore = true
            return nil
        }
    }

    /// Adopts an open walk, or closes a stale one as abandoned.
    func takeUp(_ saved: TrailWalkRecord, from state: HikeLocalState, along hike: Hike, at now: Date) {
        var open = saved
        guard !open.isStale(at: now) else {
            adoptedState = state
            restore(open, hike: hike)
            finish(reason: .abandoned, at: now)
            return
        }
        guard !recordingAwaitsRecovery() else {
            owesLaunchRestore = true
            return
        }
        if open.setAsideAt != nil {
            open.resume(at: now)
            open.setAsideAt = nil
            state.walkInProgress = open
            guard save(reason: "resuming a walk after its hike returned") else {
                state.walkInProgress = saved
                owesLaunchRestore = true
                return
            }
        }
        adoptedState = state
        adopt(open, hike: hike)
        tracker?.walkDidStart(hikeID: hike.id)
        // The line may have been edited on another device meanwhile. After the
        // start rather than instead of it: the widget and the Lock Screen still
        // show the walk, and it is the end that takes it down.
        checkWalkedLine(at: now)
    }

    /// Does for the walk `hike` still has, from before it went missing, what a
    /// launch and the first look at the app after it would. Asked before a walk
    /// starts, which would be written over it.
    ///
    /// - Parameter revision: The line the hike has now.
    /// - Returns: whether no other walk may start: this one is under way now, or
    ///   there was no reading whether the hike has one.
    func takeUpWalkLeftOpen(on hike: Hike, along revision: String) -> Bool {
        let left: HikeLocalState?
        do { left = try HikeLocalState.openWalkState(for: hike.id, in: context) } catch { return true }
        guard let left, var open = left.walkInProgress else { return false }
        if open.routeRevision == nil { open.routeRevision = revision }
        let now = clock()
        takeUp(open, from: left, along: hike, at: now)
        endIfAbandoned(at: now)
        endIfRouteChanged(knowing: (hike.id, revision))
        return record != nil || owesLaunchRestore
    }

    /// Takes a walk passed over off the Lock Screen and the widget, where the
    /// launch that ran it left it. The selection is published in its place only
    /// if the widget has its trail, or every launch until the hike is back would
    /// spend a reload.
    func takeDownWalk(ofMissingHike hikeID: UUID) {
        tracker?.endFollowActivity(hikeID: hikeID, onlyThisHike: true)
        tracker?.updateStoredWalk(nil, hikeID: hikeID) { [weak self] cleared in
            guard cleared != nil, let self, let tracker else { return }
            if let walkedHike, walkedHike.isAttached {
                tracker.publishRestoredWalk(on: walkedHike)
            } else {
                tracker.restoreSelectionAfterLaunch()
            }
        }
    }

    /// What ``fetchWalkedHike`` is unless a suite replaces it. Handed the
    /// context, so the closure keeps nothing alive.
    nonisolated static func fetchHike(in context: ModelContext, id: UUID) throws -> Hike? {
        try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })).first
    }

    /// Tries again a launch restore a thrown read left owed. Asked before
    /// anything starts a walk or a recording, before a Resume, on every matched
    /// fix and as the app comes to the front. Never from a body, because it can
    /// take a walk up.
    ///
    /// - Returns: whether nothing is owed now, so a walk may start.
    @discardableResult func settleOwedLaunchRestore() -> Bool {
        guard owesLaunchRestore else { return true }
        guard !isRecording else { return false }
        restoreAtLaunch()
        return !owesLaunchRestore
    }

    /// The trail whose walk a recording about to start would run beside.
    func walkBesideNewRecording() -> String? {
        settleOwedLaunchRestore()
        return walkUnderWayTitle
    }

    /// Whether the recorder, still looking as a launch begins, will find a
    /// recording. One found with a walk open was started while the walk could
    /// not be read, and goes on outranking it.
    func recordingAwaitsRecovery() -> Bool {
        guard isRecording else { return false }
        let drafts = try? context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.isRecording }))
        return drafts?.contains(where: \.ownsRecordingDraft) ?? false
    }
}
