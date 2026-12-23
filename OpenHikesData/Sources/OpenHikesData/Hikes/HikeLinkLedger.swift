//
//  HikeLinkLedger.swift
//  OpenHikesData
//
//  What this device alone knows about the links of its hikes, kept in the
//  unmirrored store. The app's `HikeLinkSharing` argues the flow.
//
//  A deletion's links are stopped by the device that made it, because another
//  device can hold a link's row before the hike it belongs to has reached it,
//  and would read a live link as an orphan. A first sighting is measured on the
//  clock that later reads it, so two devices whose clocks disagree never judge
//  one another's times.
//

import Foundation
import SwiftData

/// A hike deleted on this device, whose links are to be stopped. Written by
/// `HikeDeletion` in the deletion's own save, so a refused save takes it back
/// with the rest. Every deleted hike leaves one, linked or not, because the row
/// of a link made on another device can arrive here after the deletion.
@Model
public final class DeletedHikeLinks {
    #Index<DeletedHikeLinks>([\.hikeID])

    public var hikeID: UUID
    /// `nil` in an earlier build's note, until `HikeLinkSharing` dates it.
    public var deletedAt: Date?

    public init(hikeID: UUID, deletedAt: Date) {
        self.hikeID = hikeID
        self.deletedAt = deletedAt
    }
}

/// When this device first saw a link's row, its own or another device's. A save
/// another device sent began before its row could be seen here, so it can land
/// no later than its time limit after this, by this device's clock alone.
@Model
public final class HikeLinkSighting {
    #Index<HikeLinkSighting>([\.linkID])

    public var linkID: String
    public var firstSeen: Date

    public init(linkID: String, firstSeen: Date) {
        self.linkID = linkID
        self.firstSeen = firstSeen
    }
}
