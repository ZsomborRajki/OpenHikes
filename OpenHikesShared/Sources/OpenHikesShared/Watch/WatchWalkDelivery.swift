//
//  WatchWalkDelivery.swift
//  OpenHikesShared
//
//  Whether the watch should offer a finished walk to the phone again.
//
//  A walk sits on the disk queue until the phone's receipt takes it off, and a
//  drain, which runs on every reachability change, offers everything there. One
//  still crossing is never offered: `WCSession` keeps trying on its own, and a
//  second copy is thousands of fixes. One whose transfer failed, or that was
//  delivered with no receipt back, is offered again, which is safe because the
//  phone's import is keyed on the session ID.
//
//  Each attempt that ends without a receipt doubles the wait before the next,
//  up to ``longestRetryDelay``. Bounded in rate rather than in count, because a
//  count that ran out would strand the walk.
//
//  Kept in memory: offering everything once after a relaunch is the retry the
//  disk queue is for.
//

import Foundation

/// The watch's record of the walks it has offered the phone in this process.
public struct WatchWalkDelivery: Sendable {
    /// How long after the first unacknowledged attempt the walk is offered
    /// again.
    public static let firstRetryDelay: TimeInterval = 60
    /// The longest a walk waits between attempts, however many have failed.
    public static let longestRetryDelay: TimeInterval = 30 * 60

    private enum Stage: Sendable {
        case crossing
        case waiting(until: Date)
    }

    private struct Attempt: Sendable {
        var stage: Stage
        /// Attempts that ended without a receipt: the exponent of the wait.
        var unanswered: Int
    }

    private var attempts: [UUID: Attempt] = [:]

    public init() {
        // Nothing offered yet: every walk on the disk queue is due.
    }

    func shouldOffer(_ sessionID: UUID, at now: Date) -> Bool {
        switch attempts[sessionID]?.stage {
        case nil: true
        case .crossing: false
        case .waiting(let until): now >= until
        }
    }

    /// Whether this process has never offered the walk: the one moment worth
    /// asking `WCSession` whether a previous process left it crossing.
    func hasNeverOffered(_ sessionID: UUID) -> Bool {
        attempts[sessionID] == nil
    }

    /// Whether a drain at `now` should read this walk and offer it.
    ///
    /// A transfer the last process queued outlives it, so the first offer may
    /// find one. It is adopted rather than duplicated, and its finish arrives
    /// like any other.
    ///
    /// - Parameter isCrossing: whether `WCSession` still holds a transfer of
    ///   this walk. It searches the system's whole queue, so it is asked only
    ///   until this process first offers the walk.
    public mutating func isDue(
        _ sessionID: UUID,
        at now: Date,
        on activation: WatchLinkActivation,
        isCrossing: () -> Bool
    ) -> Bool {
        guard activation.allowsTransfers else { return false }
        if hasNeverOffered(sessionID), isCrossing() {
            handedOver(sessionID)
            return false
        }
        return shouldOffer(sessionID, at: now)
    }

    /// Hands the walk to `transfer` if it is due, and answers whether the
    /// system took it. Marked only once it has, or a walk that never reached an
    /// active session would sit unoffered until a relaunch.
    ///
    /// - Parameter transfer: submits the walk, answering whether it went.
    public mutating func offer(
        _ sessionID: UUID,
        at now: Date,
        on activation: WatchLinkActivation,
        isCrossing: () -> Bool,
        transfer: () -> Bool
    ) -> Bool {
        guard isDue(sessionID, at: now, on: activation, isCrossing: isCrossing), transfer() else { return false }
        handedOver(sessionID)
        return true
    }

    /// Records that `WCSession` took the walk, whether from this process's
    /// offer or an earlier one's.
    mutating func handedOver(_ sessionID: UUID) {
        attempts[sessionID, default: Attempt(stage: .crossing, unanswered: 0)].stage = .crossing
    }

    /// Records that `WCSession` finished with a transfer, delivered or not: no
    /// receipt has arrived, or it would have forgotten the walk. A walk not
    /// tracked here is left alone.
    public mutating func transferFinished(_ sessionID: UUID, at now: Date) {
        guard var attempt = attempts[sessionID] else { return }
        attempt.unanswered += 1
        let delay = min(
            Self.firstRetryDelay * pow(2, Double(attempt.unanswered - 1)),
            Self.longestRetryDelay
        )
        attempt.stage = .waiting(until: now.addingTimeInterval(delay))
        attempts[sessionID] = attempt
    }

    /// Forgets the walk, which the phone's receipt took off the disk queue.
    public mutating func receiptArrived(_ sessionID: UUID) {
        attempts[sessionID] = nil
    }
}
