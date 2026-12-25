//
//  TileLoadGateTests.swift
//  OpenHikesTests
//
//  The gate is the only thing standing between this app and the stall it was
//  written to prevent: without it, a zoom-to-fit over an uncached route queues
//  every missed tile's synchronous disk work for Swift's small cooperative
//  pool, and asks the tile server for every one of them, all at once. An
//  admitted load holds a thread only while that disk work runs, not while its
//  request waits; see `TileLoadGate` for what the budget bounds.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Tile load gate")
struct TileLoadGateTests {
    /// A gate of its own per test: `TileLoadGate.shared` is live in the host
    /// app, and a test that filled it would deadlock whatever else is drawing.
    let gate = TileLoadGate()

    /// Takes every slot, for ``drainTheGate()`` to hand back.
    func fillTheGate() async -> Int {
        let budget = await gate.budget
        for _ in 0..<budget { await gate.acquire() }
        return budget
    }

    func drainTheGate() async {
        for _ in 0..<(await gate.budget) { await gate.release() }
    }

    /// Waits until every spawned acquire has reached the actor and either
    /// entered or queued. Unlike a fixed sleep, this remains deterministic on
    /// a busy simulator.
    @discardableResult func waitForAcquireAttempts(
        _ expected: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async -> (active: Int, waiting: Int) {
        await settleDelegateHop(until: "\(expected) acquires to reach the gate", sourceLocation: sourceLocation) {
            let state = await gate.testState
            return state.active + state.waiting == expected
        }
        return await gate.testState
    }

    @Test("the total in flight never exceeds the budget")
    func totalIsBounded() async {
        let budget = await fillTheGate()

        // Nothing more may enter until something leaves.
        let blocked = Task { await gate.acquire() }
        let blockedState = await waitForAcquireAttempts(budget + 1)
        #expect(blockedState.active == budget, "an extra request waits rather than squeezing in")
        #expect(blockedState.waiting == 1)

        #expect(await gate.stateAfterRelease() == (budget, 0), "and is handed the freed slot itself")
        await blocked.value
        #expect(await gate.testState == (budget, 0), "and takes no other")

        await drainTheGate()
        #expect(await gate.testState == (0, 0))
    }

    /// One release per acquire drains the queue and then empties the gate: a
    /// release hands its slot to the next waiter rather than counting itself
    /// out, so the two only balance if that bookkeeping is right.
    @Test("a screenful of waiters all get in, and leave the gate empty")
    func accountingIsBalanced() async {
        let wanted = await gate.budget * 3
        let waiting = (0..<wanted).map { _ in Task { await gate.acquire() } }
        await waitForAcquireAttempts(wanted)

        for _ in 0..<wanted { await gate.release() }
        for task in waiting { await task.value }
        #expect(await gate.testState == (0, 0))
    }

    @Test("waiters are let in in the order they came", .timeLimit(.minutes(1)))
    func waitersKeepTheirOrder() async {
        let budget = await fillTheGate()
        let (stream, admissions) = AsyncStream<Int>.makeStream()
        for place in 1...3 {
            Task {
                await gate.acquire()
                admissions.yield(place)
            }
            await waitForAcquireAttempts(budget + place)
        }

        var admitted = stream.makeAsyncIterator()
        for place in 1...3 {
            #expect(await gate.stateAfterRelease() == (budget, 3 - place), "one release lets in one waiter")
            let next = await admitted.next()
            #expect(next == place)
        }

        await drainTheGate()
        #expect(await gate.testState == (0, 0))
    }
}

private extension TileLoadGate {
    /// What a release leaves, read before the waiter can wake. Afterwards a
    /// slot that went back to the pool first would count the same.
    func stateAfterRelease() -> (active: Int, waiting: Int) {
        release()
        return testState
    }
}
