//
//  TestGateTests.swift
//  OpenHikesTests
//

import Testing

/// The gate itself: one that let somebody through would leave the suites built
/// on it passing without the order they describe. Nothing here awaits a caller,
/// so a gate that keeps one too long fails the settle that names it.
@Suite("Test gate")
struct TestGateTests {
    /// Who has gone through the gate, in the order they did.
    private final class Log {
        var through: [Int] = []
    }

    private let log = Log()

    /// Sends one caller to the gate, and returns once it is held there.
    @discardableResult private func arrive(_ caller: Int, at gate: TestGate) async -> Task<Void, Never> {
        let before = gate.waiting
        let task = send(caller, to: gate)
        await settleDelegateHop(until: "caller \(caller) to be held") { gate.waiting > before }
        return task
    }

    @discardableResult private func send(_ caller: Int, to gate: TestGate) -> Task<Void, Never> {
        Task { [log] in
            await gate.wait()
            log.through.append(caller)
        }
    }

    private func settle(untilThrough count: Int) async {
        await settleDelegateHop(until: "\(count) callers to have gone through") {
            log.through.count >= count
        }
    }

    @Test("everyone who comes is held, and opening lets them and all later ones go on")
    func opening() async {
        let gate = TestGate()
        await arrive(1, at: gate)
        await arrive(2, at: gate)
        #expect(gate.waiting == 2)
        #expect(log.through.isEmpty)

        gate.open()
        await settle(untilThrough: 2)
        #expect(!gate.isHolding)
        send(3, to: gate)
        await settle(untilThrough: 3)
        #expect(log.through.last == 3)
    }

    @Test("letting one go picks the one held longest, and holds the rest")
    func releasingOne() async {
        let gate = TestGate()
        for caller in 1...3 { await arrive(caller, at: gate) }

        for caller in 1...3 {
            gate.releaseOne()
            await settle(untilThrough: caller)
            #expect(log.through == Array(1...caller))
            #expect(gate.waiting == 3 - caller)
        }

        // With nobody held it lets nobody go, the next to come included.
        gate.releaseOne()
        await arrive(4, at: gate)
        gate.open()
        await settle(untilThrough: 4)
    }

    @Test("a release lets go of those it holds, and the next to come is held in turn")
    func releasing() async {
        let gate = TestGate()
        await arrive(1, at: gate)
        await arrive(2, at: gate)
        gate.release()
        await settle(untilThrough: 2)

        await arrive(3, at: gate)
        #expect(log.through.count == 2)
        gate.release()
        await settle(untilThrough: 3)
    }

    @Test("a gate that starts open holds nobody until it is closed")
    func closing() async {
        let gate = TestGate(isOpen: true)
        send(1, to: gate)
        await settle(untilThrough: 1)

        gate.close()
        await arrive(2, at: gate)
        gate.open()
        await settle(untilThrough: 2)
    }

    @Test("a caller cancelled while it is held stays held")
    func cancelledCaller() async {
        let gate = TestGate()
        let caller = await arrive(1, at: gate)
        caller.cancel()
        await settleDelegateHop()
        #expect(gate.isHolding)
        #expect(log.through.isEmpty)

        gate.open()
        await settle(untilThrough: 1)
    }
}
