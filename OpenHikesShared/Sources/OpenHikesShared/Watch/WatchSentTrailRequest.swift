//
//  WatchSentTrailRequest.swift
//  OpenHikesShared
//
//  The watch asking the phone for the trails sent to it that it keeps no
//  good copy of (#1992).
//
//  ## Why the watch asks
//
//  The phone sends a trail once, when the hiker presses *Send to Apple
//  Watch*, and owes it until the session has taken it
//  (``WatchSentHikes``). After that nothing on the phone can tell that it
//  never landed: a transfer that failed on its way, another watch paired, the
//  app put on the watch again, or a copy a library let go. The watch can, so
//  after every library and at every activation it asks for each trail the
//  library lists as sent with no copy kept (``WatchSentTrailShelf``), and the
//  phone sends it again by the door a send takes, unless a copy has gone
//  since that library was written
//  (``WatchSentHikes/answersRequest(for:askedUnder:onItsWay:)``).
//
//  The same request refreshes the copies kept when the junction warnings
//  come on, since a trail read with them off carries none, and out of range
//  the watch would tap at no fork.
//
//  ## One waiting, as its hikes and its newest library
//
//  A `transferUserInfo` like every request from the watch, so asking out of
//  range is asking later. A request still queued when the next is made is
//  folded into it (``merging(_:)``), so a watch out of range for days holds
//  one, which asks for everything any of them did.
//

import Foundation

/// The sent trails a watch keeps no copy of, or keeps one read before the
/// junction warnings came on, asked for to keep.
public struct WatchSentTrailRequest: SharedPayload, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    /// The hikes to send again, in the library's order.
    public let hikeIDs: [UUID]
    /// When the library the watch asked under was written, by the phone's
    /// clock. A copy handed over after it is on its way and is not sent
    /// twice.
    public let librarySentAt: Date

    public init(hikeIDs: [UUID], librarySentAt: Date) {
        self.hikeIDs = hikeIDs
        self.librarySentAt = librarySentAt
        schemaVersion = Self.currentSchemaVersion
    }

    /// This request with `earlier`, still queued, folded in: every hike any
    /// of them asks for, once, and the newest library among them.
    public func merging(_ earlier: [Self]) -> Self {
        var seen = Set(hikeIDs)
        var hikeIDs = hikeIDs
        for hikeID in earlier.flatMap(\.hikeIDs) where seen.insert(hikeID).inserted {
            hikeIDs.append(hikeID)
        }
        let newest = earlier.map(\.librarySentAt).reduce(librarySentAt) { max($0, $1) }
        return Self(hikeIDs: hikeIDs, librarySentAt: newest)
    }
}
