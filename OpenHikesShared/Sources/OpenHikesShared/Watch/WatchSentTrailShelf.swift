//
//  WatchSentTrailShelf.swift
//  OpenHikesShared
//
//  What the watch does with a trail the phone sent it unasked (#1992): which
//  copies it keeps, which arrival replaces a copy kept, and when opening the
//  trail draws the copy kept.
//
//  ## Kept for as long as the library lists it
//
//  The phone's list of sent hikes is the authority (``WatchSentHikes``), and
//  it reaches the watch on the library. So the watch keeps a sent trail while
//  the library it holds lists it, and lets it go when a library stops. One
//  rule more, because the trail and the library cross by different doors — a
//  user-info transfer and the application context — in either order: a
//  library that left the phone before the trail was read cannot have listed
//  it, so it says nothing, and the trail stays until a later library does.
//  Both stamps are the phone's clock, so they compare.
//
//  ## Opening one draws the copy kept
//
//  The point of keeping it: opened out of range, the trail is drawn and
//  followed from the copy on the watch, rather than waiting on a request the
//  phone cannot answer. The request still goes, naming the copy now held, so
//  a route edited since is sent again when the phone is back — the rule
//  ``WatchTrailRequest/heldRevision`` already keeps for the trail held.
//
//  ## Why it is here
//
//  The watch has no test bundle. `WatchModel` asks these and does what they
//  say to its disk, so the decisions run under `swift test`.
//

import Foundation

/// The watch's decisions about the trails the phone sent it.
public enum WatchSentTrailShelf {
    /// Whether the watch keeps the sent trail `hikeID`, read by the phone at
    /// `sentAt`, under the library it holds: while `library` lists it as
    /// sent, and while `library` is older than the trail and so cannot have.
    public static func keeps(_ hikeID: UUID, sentAt: Date, under library: WatchLibraryDigest) -> Bool {
        library.isSent(hikeID) || library.sentAt <= sentAt
    }

    /// Whether `arriving`, a copy of a trail the watch keeps as sent,
    /// replaces the copy `kept`: a later read of it, whether sent again or
    /// answering a request. An earlier one would put a route edited since
    /// back on the watch.
    public static func replaces(_ kept: WatchTrailPackage?, with arriving: WatchTrailPackage) -> Bool {
        guard let kept else { return true }
        return arriving.sentAt > kept.sentAt
    }

    /// Whether the copy `kept` of a sent trail should be drawn in place of
    /// `held`: always over another trail or none, and over the same trail
    /// only when it is a later read with something in it that differs. The
    /// same trail again would rebuild the matcher for nothing, and drop
    /// where the hiker was on it.
    public static func takes(_ kept: WatchTrailPackage, over held: WatchTrailPackage?) -> Bool {
        guard let held, held.hikeID == kept.hikeID else { return true }
        return kept.sentAt > held.sentAt && kept.revision != held.revision
    }
}
