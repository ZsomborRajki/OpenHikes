//
//  TaskChain.swift
//  OpenHikes
//
//  Main-actor work that has to run in the order it was asked for.
//

/// Main-actor work, one piece at a time, in the order it was asked for.
///
/// Each piece starts only once the one before it has returned, its
/// suspensions included: calls started side by side can resume in either
/// order. Nothing is cancelled, and what has been asked for still runs when
/// the chain is released, so work captures its owner weakly if it should end
/// with it.
@MainActor
final class TaskChain {
    /// The newest piece, which is waiting for every one before it. A task that
    /// has finished holds neither its work nor the task before it.
    private var tail: Task<Void, Never>?

    /// See ``LocationManager``'s deinit.
    nonisolated deinit { /* intentionally empty */ }

    /// Answers the piece's own task, for a caller that hands it on.
    @discardableResult func append(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = tail
        let next = Task {
            await previous?.value
            await work()
        }
        tail = next
        return next
    }

    /// Waits for everything asked for so far, and for what is asked for while
    /// it waits. For a suite: nothing in the app waits for a chain.
    func settle() async {
        while let last = tail {
            await last.value
            if last == tail { return }
        }
    }
}
