//
//  DeletedWatchWalk.swift
//  OpenHikesData
//
//  A walk from the watch whose hike the hiker has deleted on this phone. The
//  import recognises a second arrival by ``HikeLocalState/watchSessionID``,
//  which goes with its hike, so a retry from the watch would bring a deleted
//  hike back.
//
//  Written by `HikeDeletion` in the deletion's own save, so a refused save
//  takes it back with the rest. Unmirrored, because only this phone is ever
//  offered the walk again. Never pruned: the watch can offer one it still holds
//  any time it connects.
//

import Foundation
import SwiftData

@Model
public final class DeletedWatchWalk {
    #Index<DeletedWatchWalk>([\.sessionID])

    /// What ``HikeLocalState/watchSessionID`` held.
    public var sessionID: UUID

    public init(sessionID: UUID) {
        self.sessionID = sessionID
    }
}
