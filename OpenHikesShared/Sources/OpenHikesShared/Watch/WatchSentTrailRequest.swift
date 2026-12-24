//
//  WatchSentTrailRequest.swift
//  OpenHikesShared
//
//  The watch asking the phone for the trails sent to it that it keeps no good
//  copy of.
//
//  Once the session has taken a trail, nothing on the phone can tell that it
//  never landed: the transfer failed, another watch was paired, or the app was
//  put on the watch again. So the watch asks, after every library and at every
//  activation, and for every trail when the junction warnings come on
//  (``WatchSentTrailShelf/trailsToAsk(under:replacing:keeping:)``).
//
//  A request still queued when the next is made is folded into it, so a watch
//  out of range for days holds one.
//

import Foundation

public struct WatchSentTrailRequest: SharedPayload, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let hikeIDs: [UUID]
    /// When the library the watch asked under was written, by the phone's
    /// clock. A copy read after it is on its way, or has landed since.
    public let librarySentAt: Date

    public init(hikeIDs: [UUID], librarySentAt: Date) {
        self.hikeIDs = hikeIDs
        self.librarySentAt = librarySentAt
        schemaVersion = Self.currentSchemaVersion
    }

    /// This request with `earlier`, still queued, folded in: every hike any of
    /// them asks for, once, and the newest library among them.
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
