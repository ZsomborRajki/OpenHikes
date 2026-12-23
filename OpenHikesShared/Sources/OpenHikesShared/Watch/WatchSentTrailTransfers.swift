//
//  WatchSentTrailTransfers.swift
//  OpenHikesShared
//
//  Which queued copies of sent trails the phone cancelled itself.
//
//  A sent trail that fails on its way is owed again (``WatchSentHikes``), and
//  `WCSession` reports a cancelled copy as failed too. Owing one of those would
//  send a trail the hiker removed, or a second copy of one already on its way.
//  So the phone notes each copy it cancels.
//

import Foundation

/// One queued copy of a sent trail, carried beside the copy's bytes: see
/// ``WatchLink/sentTrailStamp(in:)``.
public struct WatchSentTrailStamp: Hashable, Sendable {
    public let hikeID: UUID
    public let readAt: Date

    public init(hikeID: UUID, readAt: Date) {
        self.hikeID = hikeID
        self.readAt = readAt
    }
}

/// The copies this phone cancelled itself.
public struct WatchSentTrailCancellations: Equatable, Sendable {
    private var cancelled: Set<WatchSentTrailStamp> = []

    public init() {
        // Nothing cancelled yet.
    }

    public mutating func cancelled(_ stamp: WatchSentTrailStamp) {
        cancelled.insert(stamp)
    }

    /// The session reports that the copy stamped `stamp` did not arrive.
    /// Answers whether that owes the hike's trail again, and forgets one this
    /// phone cancelled.
    public mutating func failureOwesTrail(_ stamp: WatchSentTrailStamp) -> Bool {
        cancelled.remove(stamp) == nil
    }
}
