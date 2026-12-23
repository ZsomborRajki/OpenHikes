//
//  HikeWorkoutQueueTests.swift
//  OpenHikesTests
//
//  One Health operation at a time for each hike, in the order asked, and no
//  hike waiting on another's.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Hike workout queue")
struct HikeWorkoutQueueTests {
    /// The second operation is asked for before the first is held up, so by
    /// the time the first is waiting the second would have run, had it not
    /// waited its turn.
    @Test("a hike's operations run one at a time, in the order they were asked")
    func oneAtATime() async {
        let queue = HikeWorkoutQueue()
        let gate = TestGate()
        let log = Log()
        let hikeID = UUID()

        queue.enqueue(for: hikeID) {
            log.entries.append("first began")
            await gate.wait()
            log.entries.append("first ended")
        }
        let second = queue.enqueue(for: hikeID) { log.entries.append("second") }
        await settleDelegateHop(until: "the first operation is held up") { gate.isHolding }
        #expect(log.entries == ["first began"])

        gate.open()
        await second.value
        #expect(log.entries == ["first began", "first ended", "second"])
    }

    @Test("another hike's operation does not wait for one held up", .timeLimit(.minutes(1)))
    func otherHikesDoNotWait() async {
        let queue = HikeWorkoutQueue()
        let gate = TestGate()
        let log = Log()

        let held = queue.enqueue(for: UUID()) {
            await gate.wait()
            log.entries.append("held")
        }
        await settleDelegateHop(until: "the first operation is held up") { gate.isHolding }
        await queue.enqueue(for: UUID()) { log.entries.append("other") }.value
        #expect(log.entries == ["other"])

        gate.open()
        await held.value
        #expect(log.entries == ["other", "held"])
    }

    @MainActor
    private final class Log {
        var entries: [String] = []
    }
}
