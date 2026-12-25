//
//  TaskChain.swift
//  OpenHikes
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

    /// Answers the piece's own task, for a caller that hands it on.
    @discardableResult func append(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let next = Self.next(after: tail, work)
        tail = next
        return next
    }

    /// The same ordering for chains whose pieces return different types of
    /// value, such as a hike's shares and stops.
    static func next<Value: Sendable>(
        after previous: Task<Void, Never>?,
        _ work: @escaping @MainActor () async -> Value
    ) -> Task<Value, Never> {
        Task {
            await previous?.value
            return await work()
        }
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
