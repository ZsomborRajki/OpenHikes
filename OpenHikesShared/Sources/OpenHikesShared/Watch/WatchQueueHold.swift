//
//  WatchQueueHold.swift
//  OpenHikesShared
//
//  Which queued walks the watch's recorder still holds back from the phone.
//
//  A process killed between Stop's enqueue and the journal's removal leaves
//  both, and the next launch can offer that walk again while its copy is still
//  on the queue. The phone keeps the first arrival of a session, so a copy sent
//  then would lose everything recorded after Continue. A drain never sends the
//  session the recorder holds, nor any walk until the launch has read the
//  journal and knows which session that is.
//

import Foundation

/// The queued walks a drain must leave where they are, because the watch's
/// recorder may yet replace them.
public enum WatchQueueHold: Sendable, Equatable {
    /// Every walk, until the journal the last process left has been read, or
    /// the hiker has discarded one that cannot be.
    case everything
    case nothing
    /// The one session the recorder is recording or saving, or waiting on the
    /// hiker about.
    case session(UUID)

    public func holds(_ sessionID: UUID) -> Bool {
        switch self {
        case .everything: true
        case .nothing: false
        case .session(let held): held == sessionID
        }
    }

    /// Whether changing to `next` lets go of a walk this hold kept back. The
    /// drain that skipped it has to run again then, because a phone that stayed
    /// in range sends no reachability change to start one.
    public func releases(into next: Self) -> Bool {
        switch self {
        case .everything: next != .everything
        case .nothing: false
        case .session(let held): !next.holds(held)
        }
    }
}
