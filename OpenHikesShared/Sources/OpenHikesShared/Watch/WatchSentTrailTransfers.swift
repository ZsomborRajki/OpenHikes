//
//  WatchSentTrailTransfers.swift
//  OpenHikesShared
//
//  The phone's view of the trails it has queued for the watch to keep
//  (#1992): which hike and which read a queued copy is, and which of them it
//  cancelled itself.
//
//  ## Why the phone tells a cancel from a failure
//
//  A sent trail that fails on its way is owed again (``WatchSentHikes``), so
//  the next launch, or the watch asking for it, sends it again. The phone
//  also cancels copies itself: an earlier read when it queues a later one,
//  and every copy of a hike the hiker takes off. Those are not lost, and
//  owing one again would send a trail the hiker removed, or a second copy of
//  one already on its way. So the phone notes each copy it cancels, and the
//  session reporting one of those as failed owes nothing.
//
//  ## Why it is here
//
//  `WatchSessionCoordinator` holds the `WCSession`, which a hosted test cannot
//  drive. It asks this, so the decision runs under `swift test`.
//

import Foundation

/// One queued copy of a sent trail: its hike, and when it was read. Carried
/// beside the copy's bytes — see ``WatchLink/sentTrailStamp(in:)``.
public struct WatchSentTrailStamp: Hashable, Sendable {
    public let hikeID: UUID
    public let readAt: Date

    public init(hikeID: UUID, readAt: Date) {
        self.hikeID = hikeID
        self.readAt = readAt
    }
}

/// The copies of sent trails this phone cancelled itself, told apart from
/// the ones that failed on their way.
public struct WatchSentTrailCancellations: Equatable, Sendable {
    private var cancelled: Set<WatchSentTrailStamp> = []

    public init() {
        // Nothing cancelled yet.
    }

    /// Notes that this phone cancelled the copy stamped `stamp`.
    public mutating func cancelled(_ stamp: WatchSentTrailStamp) {
        cancelled.insert(stamp)
    }

    /// The session reports that the copy stamped `stamp` did not arrive.
    /// Answers whether that owes the hike's trail again: not for one this
    /// phone cancelled, which it forgets now.
    public mutating func failureOwesTrail(_ stamp: WatchSentTrailStamp) -> Bool {
        cancelled.remove(stamp) == nil
    }
}
