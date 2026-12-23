//
//  MainThreadWatchdogTests.swift
//  OpenHikesTests
//
//  A watchdog that has stopped turning reports no stalls, which looks like a
//  healthy app. So both are tested: that the loop turns, and that a blocked
//  main thread is reported at its length.
//
//  The loop sees a block only if one of its pings lands inside it, and its
//  period depends on the machine. So each attempt measures the period and
//  blocks main for longer, and a miss is followed by another attempt. The
//  reported stall is held to the time between the cycle before the block and
//  the cycle that reported it, because the host app can hold main too.
//
//  Launch starts the watchdog, once, so nothing here does. That an idle main
//  thread is never called a stall cannot be tested from inside the app.
//

#if DEBUG
import Foundation
@testable import OpenHikes
import Synchronization
import Testing

/// Collects cycles off the watchdog's thread for a test to poll.
/// `nonisolated`, or every append would be a hop onto the thread being
/// measured.
nonisolated private final class CycleLog: Sendable {
    private struct Entry: Sendable {
        let stall: Duration?
        let at: ContinuousClock.Instant
    }

    private let entries = Mutex<[Entry]>([])

    var count: Int { entries.withLock { $0.count } }

    /// The gap between the two most recent cycles: the loop's period right
    /// now.
    var latestPeriod: Duration? {
        entries.withLock { logged in
            guard logged.count >= 2 else { return nil }
            return logged[logged.count - 1].at - logged[logged.count - 2].at
        }
    }

    /// When the most recent cycle was logged. The next ping goes out after it,
    /// so no stall reported later can have begun before it.
    var latestInstant: ContinuousClock.Instant? {
        entries.withLock { $0.last?.at }
    }

    /// The first stall of at least `minimum` logged after `index` cycles, with
    /// the instant its cycle was logged, by when the stall was over.
    ///
    /// After `index`, because an earlier attempt's stall can be reported late,
    /// and it must not be held to this attempt's block.
    func firstStall(
        atLeast minimum: Duration,
        after index: Int
    ) -> (stall: Duration, at: ContinuousClock.Instant)? {
        entries.withLock { logged -> (Duration, ContinuousClock.Instant)? in
            for entry in logged.dropFirst(index) {
                if let stall = entry.stall, stall >= minimum { return (stall, entry.at) }
            }
            return nil
        }
    }

    func record(_ cycle: MainThreadWatchdog.Cycle) {
        entries.withLock { $0.append(Entry(stall: cycle.stall, at: .now)) }
    }
}

/// Stops the calling thread, the main one, for `duration`. Synchronous,
/// because `Thread.sleep` is unavailable from an `async` context.
private func blockMainThread(for duration: Duration) {
    let attosecondsPerSecond = 1e18
    let seconds = TimeInterval(duration.components.seconds)
        + TimeInterval(duration.components.attoseconds) / attosecondsPerSecond
    Thread.sleep(forTimeInterval: seconds)
}

@MainActor
@Suite("Main thread watchdog")
struct MainThreadWatchdogTests {
    /// Far longer than a healthy cycle's 0.35 s, because the watchdog's thread
    /// runs below main: on a loaded machine two cycles have taken 11.2 s.
    private static let cycleDeadline: Duration = .seconds(25)

    /// For all the attempts together.
    private static let stallDeadline: Duration = .seconds(60)

    /// Well above the watchdog's own 0.15 s threshold, so that one that
    /// reported the threshold and not the time it measured fails.
    private static let minimumStall: Duration = .milliseconds(500)

    /// So that the ping the block is aimed at lands inside it and not at its
    /// edge.
    private static let provocationMargin: Duration = .milliseconds(250)

    /// The longest main is ever held. Only a starved machine reaches it: a
    /// healthy loop asks for about 1.1 s.
    private static let blockCap: Duration = .seconds(8)

    /// How long the stall may take to be reported. The watchdog looks every
    /// 0.05 s.
    private static let reportGrace: Duration = .seconds(2)

    /// Room for the watchdog's 0.05 s tick and its hop back onto main, above
    /// the window a stall could have filled: see ``stallIsReported``.
    private static let lengthSlack: Duration = .milliseconds(500)

    /// Installs `log` for the duration of `body`, then takes it back off.
    private func observing(_ log: CycleLog, _ body: () async -> Void) async {
        MainThreadWatchdog.observeCycles { log.record($0) }
        defer { MainThreadWatchdog.observeCycles(nil) }
        await body()
    }

    /// Polls until `count` further cycles have arrived, or `deadline` passes.
    private func awaitCycles(
        _ count: Int,
        in log: CycleLog,
        before deadline: ContinuousClock.Instant
    ) async -> Bool {
        let target = log.count + count
        while log.count < target {
            guard ContinuousClock.now < deadline, await settlePollTick() else { return false }
        }
        return true
    }

    /// Two cycles, because one could be the last turn of a loop about to stop.
    @Test("the ping loop is still turning")
    func loopIsRunning() async {
        let log = CycleLog()

        await observing(log) {
            _ = await awaitCycles(2, in: log, before: ContinuousClock.now + Self.cycleDeadline)
        }

        #expect(
            log.count >= 2,
            "the watchdog produced \(log.count) ping cycles before the deadline"
        )
    }

    @Test("a blocked main thread is reported, at its real length")
    func stallIsReported() async throws {
        let log = CycleLog()
        var observed: Duration?
        var block: Duration = .zero
        var window: Duration = .zero
        var attempts = 0

        await observing(log) {
            let deadline = ContinuousClock.now + Self.stallDeadline
            while observed == nil, ContinuousClock.now < deadline {
                // The gap between two fresh cycles is the period now, free of
                // an earlier attempt's block, and the second is the moment to
                // block from.
                guard await awaitCycles(2, in: log, before: deadline),
                      let period = log.latestPeriod,
                      let anchor = log.latestInstant else { break }
                attempts += 1
                block = min(period + Self.minimumStall + Self.provocationMargin, Self.blockCap)

                // A stall reported now began after `anchor` and ended before
                // its cycle was logged. That window is wider than the block by
                // whatever else held main meanwhile.
                let mark = log.count
                blockMainThread(for: block)

                let grace = ContinuousClock.now + max(period, Self.reportGrace)
                _ = await awaitCycles(1, in: log, before: min(deadline, grace))
                if let found = log.firstStall(atLeast: Self.minimumStall, after: mark) {
                    observed = found.stall
                    window = found.at - anchor
                }
            }
        }

        let stall = try #require(
            observed,
            """
            the watchdog reported no stall of \(Self.minimumStall) or longer \
            after \(attempts) attempt(s), the last blocking main for \(block); \
            it turned \(log.count) times, so it is running but not measuring
            """
        )
        #expect(
            stall <= window + Self.lengthSlack,
            """
            a \(block) block inside a \(window) window of unanswered main was \
            reported as a stall of \(stall)
            """
        )
    }
}
#endif
