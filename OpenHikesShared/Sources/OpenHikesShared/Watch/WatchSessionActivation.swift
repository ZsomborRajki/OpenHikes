//
//  WatchSessionActivation.swift
//  OpenHikesShared
//
//  When the phone may hand `WCSession` a transfer, and what waits until then:
//  the phone's half of what ``WatchLinkActivation`` is for the watch.
//
//  On iOS an activated session can stop being usable. When the hiker switches
//  to another paired watch it becomes inactive, then deactivated, and only a
//  second `activate()` brings it back. Trails and receipts finish
//  asynchronously and can land in that window. What waits:
//
//  - Every trail answering a request, in order. Only the watch knows which
//    answer it wants, so keeping the newest alone could keep the one it drops.
//  - One sent trail per hike, the latest read of it.
//  - One receipt per walk.
//
//  A transfer may go only when the delegate's last report and the session's own
//  state both allow it. A switch moves the state before
//  `sessionDidBecomeInactive` reaches the main actor; and right after an
//  activation the report still says no, so nothing overtakes what was held.
//
//  What is held goes at the next activation, which may be of another watch. The
//  one whose receipt was lost offers its walk again.
//

import Foundation

public struct WatchSessionActivation: Equatable, Sendable {
    /// What a successful activation lets go. Send it in this order.
    public struct Release: Equatable, Sendable {
        /// Oldest first.
        public let packages: [WatchTrailPackage]
        /// One per hike, as last read, in the order they were first held.
        public let sentTrails: [WatchTrailPackage]
        /// One per walk, oldest first.
        public let receipts: [WatchWalkReceipt]
    }

    /// Whether the last thing the session reported is that it activated.
    private var isActivated = false
    private var heldPackages: [WatchTrailPackage] = []
    private var heldSentTrails: [WatchTrailPackage] = []
    private var heldReceipts: [WatchWalkReceipt] = []

    public init() {
        // Not activated: nothing may cross and nothing is waiting yet.
    }

    /// Whether `transferUserInfo` may be called now.
    ///
    /// - Parameter sessionActivated: whether the session's own
    ///   `activationState` is `.activated` at this moment.
    public func allowsTransfers(sessionActivated: Bool) -> Bool {
        isActivated && sessionActivated
    }

    public mutating func hold(_ package: WatchTrailPackage) {
        heldPackages.append(package)
    }

    /// Keeps a sent trail in place of an earlier read of the same hike, and not
    /// of a later one: two reads can finish in either order, when the first
    /// waits on a trail graph download.
    public mutating func hold(sent package: WatchTrailPackage) {
        if let index = heldSentTrails.firstIndex(where: { $0.hikeID == package.hikeID }) {
            guard package.sentAt >= heldSentTrails[index].sentAt else { return }
            heldSentTrails[index] = package
        } else {
            heldSentTrails.append(package)
        }
    }

    public mutating func hold(_ receipt: WatchWalkReceipt) {
        guard !heldReceipts.contains(where: { $0.sessionID == receipt.sessionID }) else { return }
        heldReceipts.append(receipt)
    }

    /// The session became inactive, which on iOS is the start of a switch to
    /// another watch.
    public mutating func becameInactive() {
        isActivated = false
    }

    /// The session answered `activate()`, at launch or at the end of a switch.
    ///
    /// - Parameter activated: whether the session's state is `.activated`. It
    ///   cannot transfer in `.inactive` either.
    /// - Returns: what to send now, or `nil` if this answer opened nothing: a
    ///   failure, or a repeat of the success.
    public mutating func finished(activated: Bool) -> Release? {
        guard activated else {
            isActivated = false
            return nil
        }
        guard !isActivated else { return nil }
        isActivated = true
        defer {
            heldPackages = []
            heldSentTrails = []
            heldReceipts = []
        }
        return Release(packages: heldPackages, sentTrails: heldSentTrails, receipts: heldReceipts)
    }
}
