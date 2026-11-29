//
//  TileLoadGateTests+Cancellation.swift
//  OpenHikesTests
//
//  A caller cancelled while it waits for a slot leaves the queue at once,
//  holding nothing (#1705). It used to hear of its cancellation only once a
//  slot reached it, so a download stopped while the map held every slot
//  stayed queued for as long as the map kept them.
//
//  These hold every slot and never free one where a waiter must leave
//  without it, and wait for the queue with a deadline rather than for the
//  waiter itself: a gate that kept a cancelled waiter would otherwise hang
//  the suite instead of failing it.
//

import Foundation
@testable import OpenHikes
import Testing

/// The order in which callers were let in, which the gate's counts cannot
/// show.
private actor AdmissionOrder {
    private(set) var names: [String] = []

    func admit(_ name: String) {
        names.append(name)
    }
}

extension TileLoadGateTests {
    /// Polls the gate until `condition` holds or five seconds pass, and says
    /// which.
    private func waitForGate(_ condition: (TileLoadGate.TestState) -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if condition(await gate.testState) { return true }
            guard await settlePollTick() else { return false }
        }
        return condition(await gate.testState)
    }

    /// Fills every slot, the download's share included.
    private func fillTheGate() async throws -> (total: Int, background: Int) {
        let (total, background) = await gate.budgets
        try await holdSlots(total - background, .interactive)
        try await holdSlots(background, .background)
        return (total, background)
    }

    /// Hands back what ``fillTheGate()`` took.
    private func drainTheGate(total: Int, background: Int) async {
        await releaseSlots(total - background, .interactive)
        await releaseSlots(background, .background)
    }

    /// What #1705 asked for: no slot is freed between the cancellation and
    /// the waiter's coming back.
    @Test("a waiter cancelled while every slot is held leaves at once, holding none", .timeLimit(.minutes(1)))
    func cancelledWaiterLeavesAtOnce() async throws {
        let (total, background) = try await fillTheGate()
        let waiter = Task { try await gate.acquire(.background) }
        #expect(await waitForAcquireAttempts(total + 1).backgroundWaiters == 1)

        waiter.cancel()
        try #require(
            await waitForGate { $0.backgroundWaiters == 0 },
            "a cancelled waiter kept its place until a slot came"
        )
        await #expect(throws: CancellationError.self) { try await waiter.value }

        let state = await gate.testState
        #expect(state.total == total, "it took no slot on its way out")
        #expect(state.background == background)
        await drainTheGate(total: total, background: background)
        #expect(await gate.inFlight.total == 0)
    }

    /// Taken from the middle of the queue, a waiter leaves the rest as they
    /// were: the map first, then the download's tiles in the order they came.
    @Test("the waiters behind a cancelled one keep their order and priority", .timeLimit(.minutes(1)))
    func cancellationKeepsTheQueuesRules() async throws {
        let (total, background) = try await fillTheGate()
        let order = AdmissionOrder()
        let first = Task {
            try await gate.acquire(.background)
            await order.admit("first")
        }
        _ = await waitForAcquireAttempts(total + 1)
        let cancelled = Task {
            try await gate.acquire(.background)
            await order.admit("cancelled")
        }
        _ = await waitForAcquireAttempts(total + 2)
        let last = Task {
            try await gate.acquire(.background)
            await order.admit("last")
        }
        _ = await waitForAcquireAttempts(total + 3)
        let map = Task {
            try await gate.acquire(.interactive)
            await order.admit("map")
        }
        _ = await waitForAcquireAttempts(total + 4)

        cancelled.cancel()
        try #require(await waitForGate { $0.backgroundWaiters == 2 }, "the cancelled waiter left the queue")
        await #expect(throws: CancellationError.self) { try await cancelled.value }

        // A download's slot goes to the map, an interactive one to the tile
        // that has waited longest, and the next to the one behind it.
        await gate.release(.background)
        try await map.value
        await gate.release(.interactive)
        try await first.value
        await gate.release(.background)
        try await last.value
        #expect(await order.names == ["map", "first", "last"])

        let state = await gate.testState
        #expect(state.total == total, "each slot freed went to exactly one waiter")
        #expect(state.background == background)
        #expect(state.interactiveWaiters == 0)
        #expect(state.backgroundWaiters == 0)
        await drainTheGate(total: total, background: background)
        #expect(await gate.inFlight.total == 0)
    }

    /// The handover wins: the slot is the caller's, cancelled or not, and the
    /// caller gives it back. The downloader checks for that case on the far
    /// side of the gate.
    @Test("a waiter handed its slot before the cancellation lands keeps it", .timeLimit(.minutes(1)))
    func cancellationAfterHandoverKeepsTheSlot() async throws {
        let (total, background) = try await fillTheGate()
        let waiter = Task { try await gate.acquire(.background) }
        _ = await waitForAcquireAttempts(total + 1)

        await gate.release(.background)
        waiter.cancel()
        try await waiter.value

        let state = await gate.testState
        #expect(state.total == total, "the slot went to the waiter, and stays with it")
        #expect(state.background == background)
        await drainTheGate(total: total, background: background)
        #expect(await gate.inFlight.total == 0)
    }

    /// Whichever of a release and a cancellation reaches the gate first, the
    /// freed slot ends up in exactly one place: with the waiter, or back in
    /// the gate.
    @Test("a cancellation racing a handover leaves the gate balanced", .timeLimit(.minutes(1)))
    func cancellationRacingHandoverBalances() async throws {
        for round in 0..<50 {
            let (total, background) = try await fillTheGate()
            let waiter = Task { try await gate.acquire(.background) }
            _ = await waitForAcquireAttempts(total + 1)

            if round.isMultiple(of: 2) {
                waiter.cancel()
                await gate.release(.background)
            } else {
                await gate.release(.background)
                waiter.cancel()
            }
            // Let in, it holds the freed slot; turned away, the gate does.
            if case .success = await waiter.result {
                await gate.release(.background)
            }
            await releaseSlots(total - background, .interactive)
            await releaseSlots(background - 1, .background)

            let state = await gate.testState
            #expect(state.total == 0, "round \(round)")
            #expect(state.background == 0, "round \(round)")
            #expect(state.interactiveWaiters + state.backgroundWaiters == 0, "round \(round)")
        }
    }

    @Test("a caller cancelled before it asks is not let in, with every slot free")
    func cancelledCallerIsNotLetIn() async {
        let caller = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await gate.acquire(.background)
        }
        await #expect(throws: CancellationError.self) { try await caller.value }
        #expect(await gate.inFlight.total == 0)
    }
}
