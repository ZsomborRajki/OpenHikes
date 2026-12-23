//
//  WatchSentTrailShelf.swift
//  OpenHikesShared
//
//  What the watch does with a trail the phone sent it unasked: which copies it
//  keeps, which arrival replaces a copy kept, and when opening the trail draws
//  it.
//
//  A sent trail is kept while the library lists it (``WatchSentHikes``). The
//  trail and the library cross by different doors, in either order, so a
//  library that left the phone before the trail was read cannot have listed it,
//  and says nothing. Both stamps are the phone's clock.
//
//  The copy kept is the latest read the watch has. A sent trail is read when
//  the hiker presses Send and can wait on a graph download, so an answer to the
//  watch's own request can be read later and land first.
//
//  Opened out of range, the trail is drawn from the copy kept, and the request
//  still goes, naming it, so a route edited since is sent when the phone is
//  back.
//

import Foundation

public enum WatchSentTrailShelf {
    /// Whether the watch keeps the sent trail `hikeID`, read by the phone at
    /// `sentAt`, under the library it holds.
    public static func keeps(_ hikeID: UUID, sentAt: Date, under library: WatchLibraryDigest) -> Bool {
        library.isSent(hikeID) || library.sentAt <= sentAt
    }

    /// Whether `arriving` replaces the copy `kept`: a later read of it does.
    public static func replaces(_ kept: WatchTrailPackage?, with arriving: WatchTrailPackage) -> Bool {
        guard let kept else { return true }
        return arriving.sentAt > kept.sentAt
    }

    /// What to keep as the sent trail `arriving` lands, or `nil` for nothing.
    /// `held`, the trail drawn, is kept instead when it is a later read of the
    /// same trail: an answer that crossed ahead of the trail sent.
    public static func copy(
        keeping arriving: WatchTrailPackage,
        kept: WatchTrailPackage?,
        held: WatchTrailPackage?
    ) -> WatchTrailPackage? {
        var latest = arriving
        if let held, held.hikeID == arriving.hikeID, held.sentAt > arriving.sentAt { latest = held }
        return replaces(kept, with: latest) ? latest : nil
    }

    /// Whether `answer`, the reply to a request, is kept as the copy of a sent
    /// trail. Also when the trail is listed and no copy has landed yet, so that
    /// the package on its way, an earlier read, cannot become the copy kept.
    public static func keeps(
        answer: WatchTrailPackage,
        kept: WatchTrailPackage?,
        under library: WatchLibraryDigest
    ) -> Bool {
        guard kept != nil || library.isSent(answer.hikeID) else { return false }
        return replaces(kept, with: answer)
    }

    /// The sent trails to ask the phone for once `library` has replaced
    /// `previous`: each one listed with no copy in `kept`, and every one when
    /// `library` turns the junction warnings on, because a copy read with them
    /// off carries no junctions. `previous` is `nil` at an activation, which
    /// asks only for what is missing.
    public static func trailsToAsk(
        under library: WatchLibraryDigest,
        replacing previous: WatchLibraryDigest?,
        keeping kept: [UUID]
    ) -> [UUID] {
        let warningsCameOn = library.isJunctionWarningsOn && previous.map { !$0.isJunctionWarningsOn } ?? false
        let keptIDs = Set(kept)
        return library.sent.map(\.id).filter { warningsCameOn || !keptIDs.contains($0) }
    }

    /// Whether the copy `kept` should be drawn in place of `held`: over the
    /// same trail only when it is a later read that differs, because the same
    /// trail again would drop where the hiker was on it.
    public static func takes(_ kept: WatchTrailPackage, over held: WatchTrailPackage?) -> Bool {
        guard let held, held.hikeID == kept.hikeID else { return true }
        return kept.sentAt > held.sentAt && kept.revision != held.revision
    }
}
