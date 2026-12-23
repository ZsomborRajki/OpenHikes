//
//  HikeShareLink.swift
//  OpenHikesData
//
//  One link a hike was shared by: a record in the public database that
//  openhikes.app reads, named by the link's id. The app's `HikeLinkSharing`
//  argues the flow; this is what it leaves behind.
//
//  ## A row of its own, mirrored
//
//  A link is the one thing this app puts where strangers can read it without
//  a reviewer between, so the ids are kept where every one of the hiker's
//  devices can find them and stop them. And each id is a row of its own
//  rather than an entry in a list on ``Hike``: mirroring settles two devices
//  writing one column by keeping the last write, so two devices sharing the
//  same hike before either heard of the other would each save a list, and
//  one list's id would be lost with its record still live. Two rows are two
//  records, and both arrive.
//
//  Joined to the hike by ``hikeID`` and not by a relationship, so deleting a
//  hike does not take its links' names with it: the device that deletes a
//  hike stops its links (``DeletedHikeLinks``), and needs their names to.
//
//  ## Named before it exists
//
//  A row is written *before* its record is saved, and confirmed once the
//  save has landed. A save whose answer never came back (the app killed, the
//  connection gone mid-request) may still have made the record, and a record
//  nothing names could never be stopped. Only a confirmed link is handed out
//  again.
//
//  A mirrored `@Model`, so its shape is a storage contract and a CloudKit
//  record type, `CD_HikeShareLink`, which has to be in the container before
//  a build that writes it (*Schema and migration policy* in `AGENTS.md`).
//

import Foundation
import SwiftData

/// A link a hike was shared by.
@Model
public final class HikeShareLink {
    #Index<HikeShareLink>([\.hikeID], [\.linkID])

    // Every non-optional column carries an inline default, because mirroring
    // refuses to open a store whose mandatory attributes cannot be backfilled.

    /// The record name in the public database, which is also the link's
    /// path: `https://openhikes.app/<linkID>`.
    public var linkID: String = ""
    /// The hike this link shows.
    public var hikeID = UUID()
    /// SHA-256 of the document the record holds, in hex: what says whether
    /// the hike has changed since, and so whether sharing it again hands out
    /// this link or makes a new one. Emptied when an unconfirmed link is
    /// stopped, so that a record landing after the stop is deleted.
    public var digest: String = ""
    /// Whether the record is known to have been saved. A link not yet
    /// confirmed is never handed out, and is deleted by *Stop Sharing* like
    /// any other.
    public var isConfirmed: Bool = false
    /// When the row was written, just before its record was first sent:
    /// what says, on a device that did not send it, whether the save could
    /// still land.
    public var createdAt = Date.distantPast

    public init(linkID: String, hikeID: UUID, digest: String, createdAt: Date) {
        self.linkID = linkID
        self.hikeID = hikeID
        self.digest = digest
        self.createdAt = createdAt
    }
}

public extension HikeShareLink {
    /// Every link of the hike `hikeID`, oldest first.
    static func links(of hikeID: UUID, in context: ModelContext) throws -> [HikeShareLink] {
        try context.fetch(FetchDescriptor(predicate: sharing(hikeID), sortBy: [SortDescriptor(\.createdAt)]))
    }

    /// The links of the hike `hikeID`: what a `@Query` of them filters by.
    static func sharing(_ hikeID: UUID) -> Predicate<HikeShareLink> {
        #Predicate { $0.hikeID == hikeID }
    }
}
