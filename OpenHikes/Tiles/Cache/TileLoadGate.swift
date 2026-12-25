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
/// Cancellation changes nothing here: a caller cancelled while it waits still
/// takes its turn, and gives the slot back like any other.
actor TileLoadGate {
    static let shared = TileLoadGate()

    /// Pipelines allowed at once.
    private let totalBudget: Int

    /// The app's budget is the default. A test widens it past whatever it is
    /// measuring.
    init(totalBudget: Int = 6) {
        self.totalBudget = totalBudget
    }

    private var active = 0
    /// FIFO. A `Deque`, because a stalled provider can leave a screenful of
    /// tiles queued here.
    private var waiters: Deque<CheckedContinuation<Void, Never>> = []

    /// Waits for a slot. Every caller must ``release()`` it.
    func acquire() async {
        if active < totalBudget {
            active += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// Gives a slot back, straight to the next waiter when there is one, so
    /// `active` never dips below what is in flight.
    func release() {
        guard waiters.isEmpty else {
            waiters.removeFirst().resume()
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
