//
//  HikeLinkLedger.swift
//  OpenHikesData
//
//  What this device alone knows about the links of its hikes, kept in the
//  unmirrored store: hikes deleted here whose links are still to be stopped,
//  and when each link was first seen here. The app's `HikeLinkSharing`
//  argues both.
//
//  Unmirrored for the reason ``DeletedWatchWalk`` is: each answers a
//  question about this device. A deletion is stopped by the device that
//  made it, because another device can hold a link's row before the hike it
//  belongs to has reached it, and would read a live link as an orphan. And
//  a first sighting is measured on the clock that later reads it, so two
//  devices whose clocks disagree never judge one another's times. Neither
//  costs a `CD_` record type.
//

import Foundation
import SwiftData

/// A hike deleted on this device, whose links are to be stopped.
///
/// Written by `HikeDeletion` in the same save that takes the hike out, so a
/// refused save takes it back with the rest. Every deleted hike leaves one,
/// linked or not, because a link made on another device can have its row
/// arrive here after the deletion; `HikeLinkSharing` decides when it goes.
@Model
public final class DeletedHikeLinks {
    #Index<DeletedHikeLinks>([\.hikeID])

    public var hikeID: UUID
    /// When the hike was deleted, by this device's clock. `nil` in a note an
    /// earlier build wrote, until `HikeLinkSharing` dates it.
    public var deletedAt: Date?

    public init(hikeID: UUID, deletedAt: Date) {
        self.hikeID = hikeID
        self.deletedAt = deletedAt
    }
}

/// When this device first saw a link's row: its own, as it wrote it, or
/// another device's, as it arrived.
///
/// A save another device sent began before its row could be seen here, so a
/// save can land no later than its time limit after this, by this device's
/// clock alone.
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
