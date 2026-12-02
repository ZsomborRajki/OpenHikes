//
//  HikeShareLink.swift
//  OpenHikesData
//
//  One link a hike was shared by: a record in the public database that
//  openhikes.app reads, named by the link's id. The app's `HikeLinkRequest`
//  argues the flow; this is what it leaves on the hike.
//
//  Kept on ``Hike`` and mirrored, so whichever of the hiker's devices made a
//  link, any of them can stop it. A link is the one thing this app puts
//  where strangers can read it without a reviewer between, so being unable
//  to take one down from the phone in hand is the failure this column is
//  for.
//
//  A link is written here *before* its record is saved, and confirmed once
//  the save has landed. A save whose answer never came back (the app killed,
//  the connection gone mid-request) may still have made the record, and a
//  record nothing names could never be stopped. So the hike names every link
//  that might exist, and only the confirmed ones are handed out again.
//
//  A stored type, so its shape is a storage contract: the column is
//  `CD_shareLinks`, and an installed build has to keep reading what an
//  earlier one wrote (*Schema and migration policy* in `AGENTS.md`).
//

import Foundation

/// A link a hike was shared by.
nonisolated public struct HikeShareLink: Codable, Hashable, Sendable {
    /// The record name in the public database, which is also the link's
    /// path: `https://openhikes.app/<id>`.
    public var id: String
    /// SHA-256 of the document the record holds, in hex: what says whether
    /// the hike has changed since, and so whether sharing it again hands out
    /// this link or makes a new one.
    public var digest: String
    /// Whether the record is known to have been saved. A link not yet
    /// confirmed is never handed out, and is deleted by *Stop Sharing* like
    /// any other.
    public var isConfirmed: Bool

    public init(id: String, digest: String, isConfirmed: Bool) {
        self.id = id
        self.digest = digest
        self.isConfirmed = isConfirmed
    }
}

public extension Hike {
    /// The newest link that holds `digest` and is known to exist, which
    /// sharing the unchanged hike again hands out rather than making another.
    func confirmedShareLink(holding digest: String) -> HikeShareLink? {
        shareLinks.last { $0.isConfirmed && $0.digest == digest }
    }

    /// Whether any link may be live: what offers *Stop Sharing Link*.
    var isSharedByLink: Bool { !shareLinks.isEmpty }
}
