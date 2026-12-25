//
//  TestGate.swift
//  OpenHikesTests
//

import Synchronization

/// Holds the work that reaches it until a test lets it go on, so that a suite
/// can decide what happens meanwhile. It holds every caller, in the order they
/// came: a stub that holds only its first call asks only for that one.
///
/// A task cancelled while it is held stays held, as work that takes no notice
/// of a cancellation does. So a test that awaits work nobody lets go of never
/// ends: its time limit records an issue, and the run hangs all the same. Let
/// go in a `defer` wherever a test can leave before it does so itself.
nonisolated final class TestGate: Sendable {
    private struct State {
        var isOpen: Bool
        var held: [CheckedContinuation<Void, Never>] = []
    }

    private let state: Mutex<State>

    /// - Parameter isOpen: Whether everyone goes through until ``close()``.
    init(isOpen: Bool = false) {
        state = Mutex(State(isOpen: isOpen))
    }

    /// How many callers it is holding now. This is what to wait on before one
    /// is let go: a stub's own count of its calls moves a moment earlier.
    var waiting: Int { state.withLock(\.held.count) }

    var isHolding: Bool { waiting > 0 }

    func wait() async {
        await withCheckedContinuation { caller in
            let goesThrough = state.withLock { state in
                if !state.isOpen { state.held.append(caller) }
                return state.isOpen
            }
            if goesThrough { caller.resume() }
        }
    }

    /// Holds whoever comes from here on.
    func close() {
        state.withLock { $0.isOpen = false }
    }

    /// Lets the caller held longest go on, and holds the rest.
    func releaseOne() {
        let first = state.withLock { $0.held.isEmpty ? nil : $0.held.removeFirst() }
        first?.resume()
    }

    /// Lets everyone held now go on. It leaves the gate as it is, so whoever
    /// comes to a closed one later is held in turn.
    func release() {
        takeHeld(opening: false).forEach { $0.resume() }
    }

    /// Lets everyone go on, those still to come included.
    func open() {
        takeHeld(opening: true).forEach { $0.resume() }
    }

    private func takeHeld(opening: Bool) -> [CheckedContinuation<Void, Never>] {
        state.withLock { state in
            if opening { state.isOpen = true }
            defer { state.held = [] }
            return state.held
        }
    }
}
