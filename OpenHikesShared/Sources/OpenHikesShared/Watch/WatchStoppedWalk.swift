//
//  WatchStoppedWalk.swift
//  OpenHikesShared
//
//  What becomes of a watch recording once Stop has been pressed.
//
//  Stop ends the workout session and the location feed, and must not end the
//  walk: until it is on the disk queue it exists in the recorder's memory
//  alone. So a walk that could not be written stays ``unsaved(_:)``, under the
//  same session ID, until a retry writes it or the hiker throws it away.
//

import Foundation

/// A recording after Stop.
public enum WatchStoppedWalk: Equatable, Sendable {
    case saved(WatchRecordedWalk)
    /// Nothing worth keeping: see ``WatchRecordedWalk/isWorthKeeping``.
    case tooShort
    /// Stopped, and not on the disk queue: the only copy of the walk.
    case unsaved(WatchRecordedWalk)

    /// An attempt to keep a walk: the first, made the moment it stops, or a
    /// retry.
    ///
    /// - Parameter write: puts a walk on the disk queue and says whether it is
    ///   there.
    public static func settle(
        _ walk: WatchRecordedWalk?,
        writing write: (WatchRecordedWalk) async -> Bool
    ) async -> Self {
        guard let walk else { return .tooShort }
        return await write(walk) ? .saved(walk) : .unsaved(walk)
    }
}
