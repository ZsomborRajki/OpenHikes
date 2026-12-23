//
//  WatchTrailSelection.swift
//  OpenHikesShared
//
//  Which arriving trail the watch takes, and which it drops.
//
//  Cancelling a request reaches only the transfer still queued on this side; an
//  answer the phone is already packaging crosses anyway. So a hiker who opens
//  trail A and then trail B can be sent B and then A, and taking every arrival
//  would put A under B's screen for good. One trail asked for twice has the
//  same race, either side of an edit on the phone. The latest request may need
//  no answer at all, so read timestamps alone cannot rule out an earlier one's:
//  every request has an identity the phone echoes.
//

import Foundation

public struct WatchTrailSelection: Equatable, Sendable {
    /// The trail the hiker last opened, or the one last taken, or `nil` before
    /// either has happened in this process.
    ///
    /// Not persisted: a package that lands after a relaunch answers the last
    /// thing the hiker asked for. A refresh does not set it, or the one every
    /// launch makes would rule that package out.
    public private(set) var wantedHikeID: UUID?

    /// The last request sent, whether for a trail opened or a refresh.
    private var latestRequest: WatchTrailRequest?

    public init() {
        wantedHikeID = nil
        latestRequest = nil
    }

    /// The hiker opened `hikeID`: a package for any other trail is now late,
    /// and so is an answer to an earlier request. Send the returned request
    /// unchanged.
    @discardableResult public mutating func select(
        _ hikeID: UUID,
        holding held: WatchTrailPackage? = nil
    ) -> WatchTrailRequest {
        wantedHikeID = hikeID
        return ask(hikeID, holding: held)
    }

    /// Asks about `hikeID` again because a new library landed. It supersedes
    /// earlier answers for that trail, but is not the hiker choosing it. Send
    /// the returned request unchanged.
    public mutating func refresh(_ hikeID: UUID, holding held: WatchTrailPackage?) -> WatchTrailRequest {
        ask(hikeID, holding: held)
    }

    /// Whether `package` should replace `held`. Tell ``took(_:)`` when it does.
    ///
    /// The read timestamp orders two copies of the trail held after a relaunch,
    /// before a request has been made.
    public func accepts(_ package: WatchTrailPackage, replacing held: WatchTrailPackage?) -> Bool {
        if let wantedHikeID, package.hikeID != wantedHikeID { return false }
        if let latestRequest, package.hikeID == latestRequest.hikeID, package.requestID != latestRequest.id {
            return false
        }
        guard let held, held.hikeID == package.hikeID else { return true }
        return package.sentAt >= held.sentAt
    }

    /// The watch took `package`, so it is the trail wanted until the hiker
    /// opens another. This matters after a relaunch: the answer to the launch's
    /// refresh of the trail held before must not replace it.
    public mutating func took(_ package: WatchTrailPackage) {
        wantedHikeID = package.hikeID
    }

    /// Whether a trail the phone sent unasked should be drawn now, rather than
    /// wait until the hiker opens it: only for the trail last opened. Tell
    /// ``took(_:)`` when it is.
    public func takesSent(_ package: WatchTrailPackage, replacing held: WatchTrailPackage?) -> Bool {
        wantedHikeID == package.hikeID && WatchSentTrailShelf.takes(package, over: held)
    }

    /// Which trail to ask about again now that `digest` has landed, if any.
    ///
    /// The wanted one rather than the one held: asking cancels every trail
    /// request still queued, the one the hiker's screen is waiting on included.
    /// A trail no longer listed is not asked about, since it may have been
    /// deleted and the hiker still has the line.
    public func refreshTarget(holding held: WatchTrailPackage?, in digest: WatchLibraryDigest) -> UUID? {
        guard let hikeID = wantedHikeID ?? held?.hikeID,
              digest.hikes.contains(where: { $0.id == hikeID }) || digest.isSent(hikeID)
        else { return nil }
        return hikeID
    }

    private mutating func ask(_ hikeID: UUID, holding held: WatchTrailPackage?) -> WatchTrailRequest {
        let request = WatchTrailRequest(hikeID: hikeID, holding: held)
        latestRequest = request
        return request
    }
}
