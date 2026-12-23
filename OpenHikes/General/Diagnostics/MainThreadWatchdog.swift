//
//  MainThreadWatchdog.swift
//  OpenHikes
//
//  Debug-only safeguard: a background thread repeatedly pings the main run
//  loop and logs whenever it doesn't answer within a frame budget. It cannot
//  say what blocked the main thread. Pause in the debugger once a warning
//  fires, or profile with Instruments.
//

import Foundation
import os
import Synchronization

/// Fails a debug build if the calling thread is main, for the top of a
/// function whose cost must stay off it. Does nothing in release builds, as
/// `assert` does.
@inline(__always)
nonisolated func assertOffMainThread(
    _ message: @autoclosure () -> String,
    file: StaticString = #fileID,
    line: UInt = #line
) {
    assert(!Thread.isMainThread, message(), file: file, line: line)
}

#if DEBUG
/// `nonisolated`, because the ping loop reads these constants from a `Thread`,
/// and main-actor isolation would send every read back to the thread being
/// measured.
nonisolated enum MainThreadWatchdog {
    private static let logger = Logger(subsystem: "OpenHikes", category: "MainThreadWatchdog")

    /// Well above a dropped frame, because SwiftUI and UIKit routinely
    /// coalesce several, so that only genuine hitches are logged.
    private static let warnThreshold: TimeInterval = 0.15
    private static let pingInterval: TimeInterval = 0.2
    private static let retryInterval: TimeInterval = 0.05

    /// One turn of the ping loop, reported whether or not the main thread
    /// stalled.
    struct Cycle: Sendable {
        /// How long the main thread took to answer, when that was longer than
        /// ``warnThreshold``. `nil` on a healthy cycle.
        let stall: Duration?
    }

    /// An extra sink for every cycle, because the log is write-only from
    /// inside the process and a watchdog that has stopped turning reports no
    /// stalls at all.
    ///
    /// Read on every cycle rather than captured at `start()`, which the app
    /// has already called before any test runs.
    private static let observer = Mutex<(@Sendable (Cycle) -> Void)?>(nil)

    /// Installs `body` as the cycle observer, replacing any previous one.
    /// Pass `nil` to remove it.
    static func observeCycles(_ body: (@Sendable (Cycle) -> Void)?) {
        observer.withLock { $0 = body }
    }

    /// Set on the main queue, polled from the watchdog thread. A reference
    /// box, because the ping closure escapes and an `Atomic` is non-copyable.
    private final class PingFlag: Sendable {
        private let answered = Atomic<Bool>(false)

        func markAnswered() { answered.store(true, ordering: .releasing) }

        var isAnswered: Bool { answered.load(ordering: .acquiring) }
    }

    private static let hasStarted = Atomic<Bool>(false)

    /// Starts the watchdog. Only the first call takes effect.
    static func start() {
        let (claimed, _) = hasStarted.compareExchange(
            expected: false,
            desired: true,
            ordering: .relaxed
        )
        guard claimed else { return }

        // A dedicated `Thread` rather than a `Task`: a stall backs the
        // cooperative pool up too, and a watchdog on it would be starved by
        // the condition it reports.
        let thread = Thread {
            while true {
                let sentAt = ContinuousClock.now
                let ping = PingFlag()
                var stall: Duration?

                // The main queue rather than a `@MainActor` hop, which would
                // go through the cooperative pool first and measure that too.
                DispatchQueue.main.async {
                    ping.markAnswered()
                }

                Thread.sleep(forTimeInterval: warnThreshold)
                if !ping.isAnswered {
                    // Keep waiting so the logged duration is the real stall
                    // length, not just "at least warnThreshold".
                    while !ping.isAnswered {
                        Thread.sleep(forTimeInterval: retryInterval)
                    }
                    let elapsed = ContinuousClock.now - sentAt
                    stall = elapsed
                    let stallMsg = "Main thread unresponsive for"
                        + " \(elapsed.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 2))))"
                        + " — something synchronous (disk I/O, a big collection op,"
                        + " SwiftData work) is running on it."
                        + " Pause in the debugger or profile with Instruments to find what."
                    logger.warning("\(stallMsg, privacy: .public)")
                }

                // Lifted out of the lock before it is called: an observer that
                // reached back into the watchdog would otherwise deadlock.
                let observe = observer.withLock { $0 }
                observe?(Cycle(stall: stall))

                Thread.sleep(forTimeInterval: pingInterval)
            }
        }
        thread.name = "MainThreadWatchdog"
        // `.utility` rather than `.background`, which the scheduler may defer
        // indefinitely, so that under load the loop stops turning and reports
        // no stalls. Measured with `MainThreadWatchdogTests` on a machine
        // under heavy load: 4.1 seconds against 58.4. `.utility` is already
        // well below the main thread.
        thread.qualityOfService = .utility
        thread.start()
    }

}
#endif
