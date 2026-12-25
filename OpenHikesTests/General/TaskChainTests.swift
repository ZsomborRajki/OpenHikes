//
//  TaskChainTests.swift
//  OpenHikesTests
//

@testable import OpenHikes
import Testing

@Suite("Task chain")
struct TaskChainTests {
    /// What ran, in the order it ran.
    private final class Log {
        var lines: [String] = []
    }

    /// Something for a piece of work to hold on to.
    private final class Token {
        var uses = 0
    }

    @Test("a piece starts only once the one before it has returned")
    func keepsTheOrder() async {
        let chain = TaskChain()
        let log = Log()
        let gate = TestGate()
        chain.append {
            log.lines.append("first began")
            await gate.wait()
            log.lines.append("first ended")
        }
        chain.append { log.lines.append("second") }
        chain.append { log.lines.append("third") }

        await settleDelegateHop(until: "the first piece to be suspended") { !log.lines.isEmpty }
        // Time enough for a second piece that did not wait to have run.
        await settleDelegateHop()
        gate.open()
        await chain.settle()

        #expect(log.lines == ["first began", "first ended", "second", "third"])
    }

    @Test("settling waits for work that the work asks for")
    func settlesWorkAppendedByWork() async {
        let chain = TaskChain()
        let log = Log()
        let outerGate = TestGate()
        let innerGate = TestGate()
        chain.append {
            await outerGate.wait()
            chain.append {
                log.lines.append("inner began")
                await innerGate.wait()
                log.lines.append("inner ended")
            }
            log.lines.append("outer ended")
        }
        let waiter = Task {
            log.lines.append("waiting")
            await chain.settle()
            log.lines.append("settled")
        }

        // Waiting before there is an inner piece to see.
        await settleDelegateHop(until: "the wait to begin") { log.lines == ["waiting"] }
        outerGate.open()
        await settleDelegateHop(until: "the inner piece to be suspended") { log.lines.contains("inner began") }
        // Time enough for a wait that ended with the outer piece to have returned.
        await settleDelegateHop()
        innerGate.open()
        await waiter.value

        #expect(log.lines == ["waiting", "outer ended", "inner began", "inner ended", "settled"])
    }

    @Test("settling an idle chain returns, before any work and after it")
    func settlesWhenIdle() async {
        let chain = TaskChain()
        let log = Log()
        await chain.settle()
        chain.append { log.lines.append("one") }
        await chain.settle()
        await chain.settle()
        chain.append { log.lines.append("two") }
        await chain.settle()

        #expect(log.lines == ["one", "two"])
    }

    @Test("a chain that is done holds none of the work it ran")
    func releasesFinishedWork() async {
        let chain = TaskChain()
        weak var earlier: Token?
        weak var last: Token?
        do {
            let first = Token()
            let second = Token()
            earlier = first
            last = second
            chain.append { first.uses += 1 }
            chain.append { second.uses += 1 }
        }
        #expect(earlier != nil, "held until its turn has come")
        #expect(last != nil, "held until its turn has come")

        await chain.settle()

        #expect(earlier == nil)
        #expect(last == nil)
        withExtendedLifetime(chain) { /* the chain outlives its work */ }
    }

    @Test("releasing the chain drops nothing that was asked for")
    func runsOnAfterRelease() async {
        var chain: TaskChain? = TaskChain()
        weak let released = chain
        let log = Log()
        let gate = TestGate()
        chain?.append {
            await gate.wait()
            log.lines.append("first")
        }
        let last = chain?.append { log.lines.append("second") }
        chain = nil
        #expect(released == nil, "waiting work does not keep the chain")

        await settleDelegateHop(until: "the first piece to be held") { gate.isHolding }
        gate.open()
        await last?.value

        #expect(log.lines == ["first", "second"])
    }
}
