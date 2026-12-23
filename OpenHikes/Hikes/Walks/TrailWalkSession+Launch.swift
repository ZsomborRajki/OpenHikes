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
//  it first: tried again, and refused while it still throws.
//

import Foundation
import OpenHikesData
import os
import SwiftData

extension TrailWalkSession {
    private static let launchLogger = Logger(subsystem: "OpenHikes", category: "TrailWalk")

    /// The open walk to settle, and its hike.
    ///
    /// A walk whose hike is missing is passed over and left on its row: the
    /// hike can come back, and ``OpenHikesModel/reclaimOrphanedLocalStates(in:)``
    /// takes the row if it does not. A hike whose fetch throws makes the whole
    /// answer unreadable.
    func openWalkAtLaunch(now: Date) -> (walk: OpenHikesModel.OpenWalkAtLaunch, hike: Hike?) {
        var hikes: [UUID: Hike] = [:]
        let walk = OpenHikesModel.openWalkAtLaunch(now: now) {
            do {
                return try context.fetch(FetchDescriptor<HikeLocalState>()).filter { state in
                    guard state.walkInProgress != nil else { return false }
                    hikes[state.hikeID] = try fetchWalkedHike(context, state.hikeID)
                    return hikes[state.hikeID] != nil
                }
            } catch {
                Self.launchLogger.error(
                    "Left the open walk as found, unreadable: \(error.localizedDescription, privacy: .public)"
                )
                throw error
            }
        }
        switch walk {
        case .absent, .unreadable: return (walk, nil)
        case let .resume(state, _), let .abandon(state, _): return (walk, hikes[state.hikeID])
        }
    }

    /// What ``fetchWalkedHike`` is unless a suite replaces it. Handed the
    /// context, so the closure keeps nothing alive.
    nonisolated static func fetchHike(in context: ModelContext, id: UUID) throws -> Hike? {
        try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })).first
    }

    /// Tries again a launch restore a thrown read left owed. Asked before
    /// anything starts a walk, and on every matched fix.
    ///
    /// - Returns: whether nothing is owed now, so a walk may start.
    func settleOwedLaunchRestore() -> Bool {
        guard owesLaunchRestore else { return true }
        restoreAtLaunch()
        return !owesLaunchRestore
    }
}
