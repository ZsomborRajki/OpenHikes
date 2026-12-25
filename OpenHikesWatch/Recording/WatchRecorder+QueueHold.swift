//
//  WatchRecorder+QueueHold.swift
//  OpenHikesWatch
//
//  Which queued walks each of the recorder's phases keeps back from the phone:
//  see ``WatchQueueHold``. Apart from `WatchRecorder.swift` for that file's
//  length.
//

import Foundation
import OpenHikesShared

extension WatchRecorder.Phase {
    /// - Parameter sessionID: the recording's session, for the phases that
    ///   carry no walk of their own. A fresh recording's is on no queue, so
    ///   holding it keeps nothing back.
    func queueHold(recording sessionID: UUID) -> WatchQueueHold {
        switch self {
        // The journal may name any of them until it has been read.
        case .checkingJournal, .unreadableJournal: .everything
        case .interrupted(let recovered, _, _): .session(recovered.sessionID)
        case .unsaved(let walk): .session(walk.sessionID)
        case .preparing, .recording, .paused, .saving: .session(sessionID)
        case .idle, .saved, .failed: .nothing
        }
    }
}
