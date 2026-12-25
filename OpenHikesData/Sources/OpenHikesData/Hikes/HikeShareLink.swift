//
//  HikeShareLink.swift
//  OpenHikesData
//
//  One link a hike was shared by: a record in the public database that
//  openhikes.app reads. The app's `HikeLinkSharing` argues the flow.
//
//  - A row is written *before* its record is saved, and confirmed once the save
//    has landed. A save whose answer never came back may still have made the
//    record, and a record nothing names could never be stopped.
//  - One link is one mirrored row, not an entry in a list on ``Hike``: a
//    mirrored column keeps the last write, so two devices sharing one hike
//    before either heard of the other would lose an id with its record still
//    live.
//  - Joined by ``hikeID`` and not by a relationship, because the device that
//    deletes a hike needs its links' names to stop them (``DeletedHikeLinks``).
//
//  Its shape is a storage contract and a CloudKit record type,
//  `CD_HikeShareLink` (*Schema and migration policy* in `AGENTS.md`).
//

import Foundation
import SwiftData

@Model
public final class HikeShareLink {
    #Index<HikeShareLink>([\.hikeID], [\.linkID])

    // Every non-optional column needs its inline default: see ``Hike``.

    /// The record name in the public database, and the link's path:
    /// `https://openhikes.app/<linkID>`.
    public var linkID: String = ""
    public var hikeID = UUID()
    /// SHA-256 of the document the record holds, in hex: whether sharing the
    /// hike again hands out this link or makes a new one. Emptied when an
    /// unconfirmed link is stopped, so that a record landing after the stop is
    /// deleted.
    public var digest: String = ""
    /// Whether the record is known to have been saved. A link not yet confirmed
    /// is never handed out.
    public var isConfirmed: Bool = false
    /// When the row was written, by the clock of the device that wrote it. It
    /// orders the links, and says when a save can no longer land (the app's
    /// `HikeLinkSharing.settleSeconds`).
    public var createdAt = Date.distantPast

    public init(linkID: String, hikeID: UUID, digest: String, createdAt: Date) {
        self.linkID = linkID
        self.hikeID = hikeID
        self.digest = digest
        self.createdAt = createdAt
    }
}

public extension HikeShareLink {
    static func links(of hikeID: UUID, in context: ModelContext) throws -> [HikeShareLink] {
        try context.fetch(FetchDescriptor(predicate: sharing(hikeID), sortBy: [SortDescriptor(\.createdAt)]))
    }

    static func sharing(_ hikeID: UUID) -> Predicate<HikeShareLink> {
        #Predicate { $0.hikeID == hikeID }
    }
}
