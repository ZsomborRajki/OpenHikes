//
//  TrailWalkSession+Launch.swift
//  OpenHikes
//
//  What the launch-time restore does with the walked hike's fetch: see
//  ``TrailWalkSession/restoreAtLaunch(now:)``.
//
//  A hike that cannot be read is not a hike that is gone. The restore runs on
//  every launch, the system's background ones included, so a store error read
//  as "no hike" would end the hiker's walk for good.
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

    /// A fetch that throws touches nothing; only one that answered with no hike
    /// clears the walk, as orphaned.
    func walkedHikeAtLaunch(_ id: UUID, on state: HikeLocalState) -> Hike? {
        let found: Hike?
        do {
            found = try fetchWalkedHike(context, id)
        } catch {
            Self.launchLogger.error(
                "Left the open walk as found, its hike unreadable: \(error.localizedDescription, privacy: .public)"
            )
            owesLaunchRestore = true
            return nil
        }
        guard let found else {
            clearOrphanedWalk(on: state)
            tracker?.walkDidEnd(final: nil)
            return nil
        }
        return found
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

    /// Clears a walk whose hike is no longer in the store. A hike deleted on
    /// another device cannot touch this sidecar, so the column outlives it.
    ///
    /// Left uncleared it would be picked again at every launch, as the newest
    /// open walk, and a genuine one on another hike never adopted. The row is
    /// not deleted here: the sweep that
    /// ``OpenHikesModel/runLaunchSweeps(in:files:)`` sets going at each import
    /// owns that.
    func clearOrphanedWalk(on state: HikeLocalState) {
        state.walkInProgress = nil
        save(reason: "clearing an orphaned walk")
    }
}
