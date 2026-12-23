//
//  WatchLinkActivation.swift
//  OpenHikesShared
//
//  When the watch may hand `WCSession` a transfer, and what waits until then.
//
//  `WCSession.activate()` returns at once and answers later through its
//  delegate, and `transferUserInfo` on a session that has not activated is a
//  programmer error. A launch asks for things before that answer has come. What
//  waits:
//
//  - A library request, as a flag.
//  - The latest trail request, whole, because an answer is matched on its
//    identity: see ``WatchTrailSelection``.
//  - One request for sent trails, with every one made folded in.
//
//  A finished walk does not wait here: it is on the disk queue, and must only
//  not be marked as crossing
//  (``WatchWalkDelivery/offer(_:at:on:isCrossing:transfer:)``).
//
//  An activation that succeeds lets the requests go, once. One that fails keeps
//  them for a retry. watchOS has neither of the callbacks that take a session
//  back down, so the gate then stays open.
//

import Foundation

public struct WatchLinkActivation: Equatable, Sendable {
    private enum Stage: Equatable, Sendable {
        /// `activate()` has not been called, or the device has no session.
        case notStarted
        case activating
        case activated
        case failed
    }

    /// What a successful activation lets go.
    public struct Release: Equatable, Sendable {
        public let asksForLibrary: Bool
        /// The latest trail request that could not be sent. Send it unchanged.
        public let trailRequest: WatchTrailRequest?
        /// Every request for sent trails that could not be sent, in one.
        public var sentTrailRequest: WatchSentTrailRequest?
    }

    private var stage = Stage.notStarted
    private var isLibraryRequestHeld = false
    private var heldTrailRequest: WatchTrailRequest?
    private var heldSentTrailRequest: WatchSentTrailRequest?

    public init() {
        // Not started: nothing may cross and nothing is waiting yet.
    }

    public var allowsTransfers: Bool { stage == .activated }

    /// Whether to call `activate()`: once to start, and once after each
    /// failure. A call while one is in flight would only add a second answer to
    /// wait for.
    public mutating func begin() -> Bool {
        switch stage {
        case .notStarted, .failed:
            stage = .activating
            return true
        case .activating, .activated:
            return false
        }
    }

    public mutating func holdLibraryRequest() {
        isLibraryRequestHeld = true
    }

    /// Keeps a trail request in place of any earlier one, because the watch
    /// holds one trail.
    public mutating func hold(_ request: WatchTrailRequest) {
        heldTrailRequest = request
    }

    /// Keeps a request for sent trails, with any held before folded in, since
    /// each may ask for trails the others do not.
    public mutating func hold(_ request: WatchSentTrailRequest) {
        heldSentTrailRequest = request.merging(heldSentTrailRequest.map { [$0] } ?? [])
    }

    /// The delegate answered.
    ///
    /// - Parameter activated: whether the session's state is `.activated`. It
    ///   cannot transfer in `.inactive` either.
    /// - Returns: what to send now, or `nil` if this answer opened nothing: a
    ///   failure, or a repeat of the success.
    public mutating func finished(activated: Bool) -> Release? {
        guard activated else {
            stage = .failed
            return nil
        }
        guard stage != .activated else { return nil }
        stage = .activated
        defer {
            isLibraryRequestHeld = false
            heldTrailRequest = nil
            heldSentTrailRequest = nil
        }
        return Release(
            asksForLibrary: isLibraryRequestHeld,
            trailRequest: heldTrailRequest,
            sentTrailRequest: heldSentTrailRequest
        )
    }
}
