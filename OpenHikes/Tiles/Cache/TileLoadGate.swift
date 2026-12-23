//
//  TileLoadGate.swift
//  OpenHikes
//
//  The admission gate for the map's tile loads.
//

import DequeModule
import Foundation

/// Bounds how many tile pipelines (request, disk reads and writes, and the move
/// into durable storage) are under way at once.
///
/// The budget bounds the synchronous tile work on Swift's cooperative pool,
/// which does not grow to absorb it, and the requests open against tile
/// servers. A slow server ties up slots, not threads, so the map takes one only
/// for a request: a tile on disk, however old, is read and drawn outside the
/// gate (``CachingTileOverlayRenderer``).
///
/// A caller cancelled while it waits leaves the queue at once, holding nothing.
/// One let in holds its slot until it releases it, cancelled or not, so a
/// cancellation just after the slot was handed over is the caller's to check.
actor TileLoadGate {
    static let shared = TileLoadGate()

    /// Pipelines allowed at once.
    private let totalBudget: Int

    /// The app's budget is the default. A test widens it past whatever it is
    /// measuring.
    init(totalBudget: Int = 6) {
        self.totalBudget = totalBudget
    }

    /// A caller waiting for a slot. Resumed with `true` when one is handed to
    /// it, and with `false` when it is cancelled first.
    private struct Waiter {
        let id: Int
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var active = 0
    /// FIFO. A `Deque`, because a stalled provider can leave a screenful of
    /// tiles queued here.
    private var waiters: Deque<Waiter> = []
    private var nextWaiterID = 0

    /// Waits for a slot. Every caller it returns to must ``release()`` it.
    /// Throws only when the caller is cancelled first, holding none.
    func acquire() async throws(CancellationError) {
        if Task.isCancelled { throw CancellationError() }
        if active < totalBudget {
            active += 1
            return
        }
        let id = nextWaiterID
        nextWaiterID += 1
        let admitted = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Cancelled since the check above: answered here, so the
                // handler's hop finds nothing to withdraw.
                guard !Task.isCancelled else {
                    continuation.resume(returning: false)
                    return
                }
                waiters.append(Waiter(id: id, continuation: continuation))
            }
        } onCancel: {
            // Hops to the actor, so it lands after this caller has queued and
            // suspended.
            Task { await self.withdraw(id) }
        }
        guard admitted else { throw CancellationError() }
    }

    /// Takes a cancelled caller out of the queue, without a slot. Not in the
    /// queue, it was handed one first and holds it until it releases it.
    private func withdraw(_ id: Int) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(returning: false)
    }

    /// Gives a slot back, straight to the next waiter when there is one, so
    /// `active` never dips below what is in flight.
    func release() {
        guard waiters.isEmpty else {
            waiters.removeFirst().continuation.resume(returning: true)
            return
        }
        active -= 1
    }

    #if DEBUG
    /// Test-only view of what the gate has handed out and who waits, in one
    /// snapshot, so a test can wait until its acquire tasks have entered or
    /// queued.
    var testState: (active: Int, waiting: Int) { (active, waiters.count) }

    var budget: Int { totalBudget }
    #endif
}
