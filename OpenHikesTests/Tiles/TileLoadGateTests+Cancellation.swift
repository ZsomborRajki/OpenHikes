//
//  TileLoadGateTests+Cancellation.swift
//  OpenHikesTests
//
//  A caller cancelled while it waits for a slot leaves the queue at once,
//  holding nothing (#1705).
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
    /// What #1705 asked for: no slot is freed between the cancellation and
    /// the waiter's coming back.
    @Test("a waiter cancelled while every slot is held leaves at once, holding none", .timeLimit(.minutes(1)))
    func cancelledWaiterLeavesAtOnce() async throws {
        let budget = try await fillTheGate()
        let waiter = Task { try await gate.acquire() }
        #expect(await waitForAcquireAttempts(budget + 1).waiting == 1)

        waiter.cancel()
        await settleDelegateHop(until: "the cancelled waiter to leave the queue") {
            await gate.testState.waiting == 0
        }
        try #require(await gate.testState.waiting == 0, "a cancelled waiter kept its place until a slot came")
        await #expect(throws: CancellationError.self) { try await waiter.value }

        #expect(await gate.testState.active == budget, "it took no slot on its way out")
        await drainTheGate()
        #expect(await gate.testState == (0, 0))
    }

    /// Taken from the middle of the queue, a waiter leaves the rest as they
    /// were, in the order they came.
    @Test("the waiters around a cancelled one keep their order", .timeLimit(.minutes(1)))
    func cancellationKeepsTheQueuesOrder() async throws {
        let budget = try await fillTheGate()
        let order = AdmissionOrder()
        var waiters: [Task<Void, any Error>] = []
        for (index, name) in ["first", "cancelled", "last"].enumerated() {
            let waiter = Task {
                try await gate.acquire()
                await order.admit(name)
            }
            waiters.append(waiter)
            await waitForAcquireAttempts(budget + index + 1)
        }

        waiters[1].cancel()
        await settleDelegateHop(until: "the cancelled waiter to leave the queue") {
            await gate.testState.waiting == 2
        }
        try #require(await gate.testState.waiting == 2, "the cancelled waiter left the queue")
        await #expect(throws: CancellationError.self) { try await waiters[1].value }

        await gate.release()
        try await waiters[0].value
        await gate.release()
        try await waiters[2].value
        #expect(await order.names == ["first", "last"])

        #expect(await gate.testState == (budget, 0), "each slot freed went to exactly one waiter")
        await drainTheGate()
        #expect(await gate.testState == (0, 0))
    }

    /// The handover wins: the slot is the caller's, cancelled or not, and the
    /// caller gives it back.
    @Test("a waiter handed its slot before the cancellation lands keeps it", .timeLimit(.minutes(1)))
    func cancellationAfterHandoverKeepsTheSlot() async throws {
        let budget = try await fillTheGate()
        let waiter = Task { try await gate.acquire() }
        await waitForAcquireAttempts(budget + 1)

        await gate.release()
        waiter.cancel()
        try await waiter.value

        #expect(await gate.testState.active == budget, "the slot went to the waiter, and stays with it")
        await drainTheGate()
        #expect(await gate.testState == (0, 0))
    }

    /// Whichever of a release and a cancellation reaches the gate first, the
    /// freed slot ends up in exactly one place: with the waiter, or back in
    /// the gate.
    @Test("a cancellation racing a handover leaves the gate balanced", .timeLimit(.minutes(1)))
    func cancellationRacingHandoverBalances() async throws {
        for round in 0..<50 {
            let budget = try await fillTheGate()
            let waiter = Task { try await gate.acquire() }
            await waitForAcquireAttempts(budget + 1)

            if round.isMultiple(of: 2) {
                waiter.cancel()
                await gate.release()
            } else {
                await gate.release()
                waiter.cancel()
            }
            // Let in, it holds the freed slot; turned away, the gate does.
            if case .success = await waiter.result { await gate.release() }
            for _ in 1..<budget { await gate.release() }

            #expect(await gate.testState == (0, 0), "round \(round)")
        }
    }

    @Test("a caller cancelled before it asks is not let in, with every slot free")
    func cancelledCallerIsNotLetIn() async {
        let caller = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await gate.acquire()
        }
        await #expect(throws: CancellationError.self) { try await caller.value }
        #expect(await gate.testState.active == 0)
    }
}
