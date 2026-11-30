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

import Foundation
import OpenHikesData
import os

extension TrailWalkSession {
    private static let launchLogger = Logger(subsystem: "OpenHikes", category: "TrailWalk")

    /// The hike an open walk at launch is on, or `nil` when there is none to
    /// adopt. A fetch that throws touches nothing; only a fetch that answered
    /// with no hike clears the walk, as orphaned.
    func walkedHikeAtLaunch(
        _ id: UUID,
        on state: HikeLocalState,
        fetch: (UUID) throws -> Hike?
    ) -> Hike? {
        let found: Hike?
        do {
            found = try fetch(id)
        } catch {
            Self.launchLogger.error(
                "Left the open walk as found, its hike unreadable: \(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
        guard let found else {
            clearOrphanedWalk(on: state)
            return nil
        }
        return found
    }
}
