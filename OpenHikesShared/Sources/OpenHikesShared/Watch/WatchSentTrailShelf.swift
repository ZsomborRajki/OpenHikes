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
//  ## The copy kept is the latest read the watch has
//
//  A sent trail is read on the phone when the hiker presses Send, and
//  packaged after, which can wait on a trail graph download; an answer to
//  the watch's own request can be read later and land first. So whichever
//  lands, the copy kept is the later read of the two: an answer replaces it,
//  and is kept for a trail listed as sent before the trail sent has landed,
//  and a sent trail landing behind a later answer keeps that answer.
//
//  ## A copy missing is asked for
//
//  The phone sends a trail once and cannot see whether it landed, so the
//  watch asks for each one its library lists as sent with no copy kept,
//  after every library and at every activation, and for every one listed
//  when the junction warnings come on
//  (``trailsToAsk(under:replacing:keeping:)``, ``WatchSentTrailRequest``).
//  The phone leaves out a copy already on its way.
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

    /// What to keep as the sent trail `arriving` lands, or `nil` for
    /// nothing: the latest read the watch has of that trail, which is
    /// `held` when that is the same trail read later, and otherwise
    /// `arriving`, if it is later than the copy `kept`.
    ///
    /// `held` is the trail drawn, and so the answer to a request: one that
    /// crossed ahead of the trail sent, which is still read and packaged on
    /// the phone after the hiker has opened it here. Kept in its place, the
    /// send's earlier read would be the route this trail opens on out of
    /// range.
    public static func copy(
        keeping arriving: WatchTrailPackage,
        kept: WatchTrailPackage?,
        held: WatchTrailPackage?
    ) -> WatchTrailPackage? {
        var latest = arriving
        if let held, held.hikeID == arriving.hikeID, held.sentAt > arriving.sentAt { latest = held }
        return replaces(kept, with: latest) ? latest : nil
    }

    /// Whether `answer`, the reply to a request, is kept as the copy of a
    /// sent trail: a later read than the copy `kept`, and of a trail the
    /// watch keeps a copy of or `library` lists as sent.
    ///
    /// Listed with no copy kept is a trail sent whose own package has not
    /// landed yet. The answer is kept then too, so that package, an earlier
    /// read when the route was edited since, cannot become the copy kept
    /// (``copy(keeping:kept:held:)``).
    public static func keeps(
        answer: WatchTrailPackage,
        kept: WatchTrailPackage?,
        under library: WatchLibraryDigest
    ) -> Bool {
        guard kept != nil || library.isSent(answer.hikeID) else { return false }
        return replaces(kept, with: answer)
    }

    /// The sent trails to ask the phone for once `library` has replaced
    /// `previous`, while the watch keeps copies of `kept`, in the library's
    /// order: each one `library` lists as sent with no copy kept, and, when
    /// `library` turns the junction warnings on, each one it lists, because a
    /// copy read with them off carries no junctions to tap at. `previous` is
    /// `nil` at an activation, which asks only for what is missing.
    public static func trailsToAsk(
        under library: WatchLibraryDigest,
        replacing previous: WatchLibraryDigest?,
        keeping kept: [UUID]
    ) -> [UUID] {
        let warningsCameOn = library.isJunctionWarningsOn && previous.map { !$0.isJunctionWarningsOn } ?? false
        let keptIDs = Set(kept)
        return library.sent.map(\.id).filter { warningsCameOn || !keptIDs.contains($0) }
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
