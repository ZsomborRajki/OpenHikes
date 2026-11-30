//
//  TrailWalkSession+Launch.swift
//  OpenHikes
//
//  What the launch-time restore does with the walked hike's fetch — see
//  ``TrailWalkSession/restoreAtLaunch(now:fetchingHike:)``. Split from the
//  session for length.
//
//  The fetch keeps the promise the sidecar's makes
//  (``OpenHikesModel/OpenWalkAtLaunch/unreadable``): a hike that cannot be
//  read is not a hike that is gone. The restore runs from the model's init on
//  every launch, the ones the system makes in the background included, so a
//  store error read as "no hike" would clear the column and end the hiker's
//  walk for good although the hike is still there.
//
//  Leaving the sidecar alone is half of it. A walk this launch could not read
//  is still the hiker's, and Start, or a run of matched fixes, would write a
//  fresh one over it on the same hike, or open a second beside it on
//  another, for the next launch to choose between. So a restore whose read
//  threw stays owed, and every way a walk starts settles it first: tried
//  again, and refused while it still throws.
//

import Foundation
import OpenHikesData
import os
import SwiftData

/// A launch's restore that a read it needed threw on, kept to be tried again.
struct OwedLaunchRestore {
    /// What the restore read the walked hike with, so the retry reads it the
    /// same way; `nil` is the session's own context.
    let fetchingHike: ((UUID) throws -> Hike?)?
}

extension TrailWalkSession {
    private static let launchLogger = Logger(subsystem: "OpenHikes", category: "TrailWalk")

    /// The hike an open walk at launch is on, or `nil` when there is none to
    /// adopt. A fetch that throws touches nothing; only a fetch that answered
    /// with no hike clears the walk, as orphaned.
    func walkedHikeAtLaunch(
        _ id: UUID,
        on state: HikeLocalState,
        fetch: (UUID) throws -> Hike?,
        owing override: ((UUID) throws -> Hike?)?
    ) -> Hike? {
        let found: Hike?
        do {
            found = try fetch(id)
        } catch {
            Self.launchLogger.error(
                "Left the open walk as found, its hike unreadable: \(error.localizedDescription, privacy: .public)"
            )
            owedLaunchRestore = OwedLaunchRestore(fetchingHike: override)
            return nil
        }
        guard let found else {
            clearOrphanedWalk(on: state)
            return nil
        }
        return found
    }

    /// The walked hike by its id, from the session's own context: what the
    /// restore reads unless a suite hands it another way.
    func fetchWalkedHike(_ id: UUID) throws -> Hike? {
        try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })).first
    }

    /// Tries again a launch restore a thrown read left owed. Asked before
    /// anything starts a walk, and on every matched fix, which is also what
    /// lets a walk whose hike could not be read at launch be taken up again
    /// once the store answers.
    ///
    /// - Returns: whether nothing is owed now, so a walk may start. `false`
    ///   while the read still throws.
    func settleOwedLaunchRestore() -> Bool {
        guard let owed = owedLaunchRestore else { return true }
        restoreAtLaunch(fetchingHike: owed.fetchingHike)
        return owedLaunchRestore == nil
    }

    /// Clears a walk whose hike is no longer in the store, on either branch
    /// of the restore: a hike deleted on the hiker's other device takes the
    /// mirrored row and cannot touch this sidecar, so the column outlives it.
    ///
    /// Left uncleared it is picked again at every launch — it is the newest
    /// open walk, and ``OpenHikesModel/openWalkAtLaunch(now:fetchingLocalStates:)``
    /// returns exactly one — so a genuine open walk on another hike is never
    /// adopted. The row itself is not deleted here:
    /// ``OpenHikesModel/reclaimOrphanedLocalStates(in:)`` owns that, and this
    /// runs in background relaunches where no sweep ever gets to.
    func clearOrphanedWalk(on state: HikeLocalState) {
        state.walkInProgress = nil
        save(reason: "clearing an orphaned walk")
    }
}
