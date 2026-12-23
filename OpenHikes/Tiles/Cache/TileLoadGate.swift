//
//  TileLoadGate.swift
//  OpenHikes
//
//  One admission gate for the map's tile loads and the bulk downloader's. A cap
//  each would let a download running under a panned map add up past both.
//

import DequeModule
import Foundation

/// Bounds how many tile pipelines (request, disk reads and writes, and the move
/// into durable storage) are under way at once, across both callers.
///
/// The budgets bound the synchronous tile work on Swift's cooperative pool,
/// which does not grow to absorb it, and the requests open against tile
/// servers. A slow server ties up slots, not threads, so the map takes one only
/// for a request: a tile on disk, however old, is read and drawn outside the
/// gate (``CachingTileOverlayRenderer``).
///
/// Admission is by ``Priority``, so a download never gets in the map's way:
///
/// - it may hold at most ``backgroundBudget`` slots, and
/// - a freed slot goes to a waiting interactive load before a background one.
///
/// A caller cancelled while it waits leaves the queue at once, holding nothing.
/// One let in holds its slot until it releases it, cancelled or not, so a
/// cancellation just after the slot was handed over is the caller's to check.
actor TileLoadGate {
    static let shared = TileLoadGate()

    enum Priority {
        /// A tile the map needs to draw. Served first.
        case interactive
        /// A tile a bulk download wants. Yields to the map.
        case background
    }

    /// Pipelines allowed at once, across every caller.
    private let totalBudget: Int
    /// The most of those a download may hold. The rest is always the map's to
    /// reach.
    private let backgroundBudget: Int

    /// The app's budgets are the defaults. A test widens them past whatever it
    /// is measuring, because a caller's own window is invisible behind a
    /// narrower gate.
    init(totalBudget: Int = 6, backgroundBudget: Int = 3) {
        self.totalBudget = totalBudget
        self.backgroundBudget = backgroundBudget
    }

    /// A caller waiting for a slot. Resumed with `true` when one is handed to
    /// it, and with `false` when it is cancelled first.
    private struct Waiter {
        let id: Int
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var active = 0
    private var activeBackground = 0
    /// FIFO. A `Deque`, because a stalled provider can leave a screenful of
    /// tiles queued here.
    private var interactiveWaiters: Deque<Waiter> = []
    private var backgroundWaiters: Deque<Waiter> = []
    private var nextWaiterID = 0

    /// Waits for a slot. Every caller it returns to must ``release(_:)`` the
    /// same priority. Throws only when the caller is cancelled first, holding
    /// none.
    func acquire(_ priority: Priority = .interactive) async throws(CancellationError) {
        if Task.isCancelled { throw CancellationError() }
        if admit(priority) { return }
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
                let waiter = Waiter(id: id, continuation: continuation)
                switch priority {
                case .interactive: interactiveWaiters.append(waiter)
                case .background: backgroundWaiters.append(waiter)
                }
            }
        } onCancel: {
            // Hops to the actor, so it lands after this caller has queued and
            // suspended.
            Task { await self.withdraw(id) }
        }
        guard admitted else { throw CancellationError() }
    }

    /// Takes a cancelled caller out of its queue, without a slot. In neither
    /// queue, it was handed one first and holds it until it releases it.
    private func withdraw(_ id: Int) {
        if let index = interactiveWaiters.firstIndex(where: { $0.id == id }) {
            interactiveWaiters.remove(at: index).continuation.resume(returning: false)
        } else if let index = backgroundWaiters.firstIndex(where: { $0.id == id }) {
            backgroundWaiters.remove(at: index).continuation.resume(returning: false)
        }
    }

    /// Gives a slot back, straight to the next eligible waiter when there is
    /// one, so `active` never dips below what is in flight.
    func release(_ priority: Priority = .interactive) {
        if priority == .background { activeBackground -= 1 }

        if !interactiveWaiters.isEmpty {
            interactiveWaiters.removeFirst().continuation.resume(returning: true)
            return
        }
        if !backgroundWaiters.isEmpty, activeBackground < backgroundBudget {
            activeBackground += 1
            backgroundWaiters.removeFirst().continuation.resume(returning: true)
            return
        }
        active -= 1
    }

    /// Takes a slot if one is available to this priority right now.
    private func admit(_ priority: Priority) -> Bool {
        guard active < totalBudget else { return false }
        if priority == .background {
            guard activeBackground < backgroundBudget else { return false }
            activeBackground += 1
        }
        active += 1
        return true
    }

    #if DEBUG
    /// Test-only view of what the gate has handed out.
    var inFlight: (total: Int, background: Int) { (active, activeBackground) }

    var budgets: (total: Int, background: Int) { (totalBudget, backgroundBudget) }

    struct TestState {
        let total: Int
        let background: Int
        let interactiveWaiters: Int
        let backgroundWaiters: Int
    }

    /// One snapshot, so a test can wait until its acquire tasks have entered or
    /// queued.
    var testState: TestState {
        TestState(
            total: active,
            background: activeBackground,
            interactiveWaiters: interactiveWaiters.count,
            backgroundWaiters: backgroundWaiters.count
        )
    }
    #endif
}
