//
//  SerialAsyncQueue.swift
//  OpenHikes
//
//  Ordered background work with a barrier, for the recording journal and the
//  shared state the widget reads.

import Foundation

/// Runs submitted operations one at a time, in submission order, off the
/// caller's task.
///
/// Chaining each operation onto the previous one's `Task` would order them
/// too, but could not say whether the queue is empty: awaiting the tail races
/// with whatever is appended meanwhile. ``drain()`` submits a barrier instead.
///
/// The buffer is unbounded because a location callback on the main actor must
/// not suspend, and two suspending sends could arrive in either order.
nonisolated final class SerialAsyncQueue: Sendable {
    typealias Operation = @Sendable () async -> Void

    private let continuation: AsyncStream<Operation>.Continuation

    /// - Parameter priority: what the operations run at, or `nil` for the
    ///   priority of whoever makes the queue.
    init(priority: TaskPriority? = nil) {
        let (stream, streamContinuation) = AsyncStream<Operation>.makeStream(
            bufferingPolicy: .unbounded
        )
        continuation = streamContinuation
        Task(priority: priority) {
            for await operation in stream {
                await operation()
            }
        }
    }

    deinit {
        // Finish and not cancel: anything already queued is a durable write
        // the hiker is owed.
        continuation.finish()
    }

    /// Submits `operation` and returns without waiting for it.
    func enqueue(_ operation: @escaping Operation) {
        continuation.yield(operation)
    }

    /// Waits until everything submitted before this call has finished. Work
    /// submitted after it may or may not have run.
    func drain() async {
        await withCheckedContinuation { checkedContinuation in
            enqueue {
                checkedContinuation.resume()
            }
        }
    }
}
