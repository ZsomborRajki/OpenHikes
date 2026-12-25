//
//  EventFeed.swift
//  OpenHikes
//
//  A one-shot message handed to whoever is listening when it is sent, the shape
//  a navigation request from outside the view tree needs.
//
//  **Never a token read by `onChange`.** That navigates inside a view update,
//  where the sheet's path and what is written with it, the selection or the
//  detent, reach its `NavigationStack` as separate passes in one frame, and
//  SwiftUI logs "tried to update multiple times per frame". Read from a stream
//  by the view's own task, they land in one transaction, as a tap's do. See
//  *The map screen* in `AGENTS.md`.
//
//  **A stream for each reader.** An `AsyncStream` has one consumer and ends for
//  good with that consumer's task, so a shared one would go dead the first time
//  a view's `.task` was torn down.
//
//  **Not swift-async-algorithms.** `AsyncChannel`'s `send` waits for a reader,
//  and there may be none for hours. `share()` hands an old message to a late
//  reader, which most readers must not act on. A sender whose late reader has
//  to have it keeps it itself, as ``HikeOpenRequests`` does.
//

import Foundation
import Synchronization

/// Messages sent to every current reader, and to nobody who arrives later.
nonisolated final class EventFeed<Element: Sendable>: Sendable {
    /// How each reader is handed a message, keyed so that a reader's leaving
    /// can take its own out. A `Mutex`, because `onTermination` runs wherever
    /// the stream ends.
    private let readers = Mutex([UUID: @Sendable (Element) -> Void]())

    init() {
        // No readers until something asks for ``events()``.
    }

    /// The messages sent from now on, for one reader. Nothing sent before the
    /// call is replayed. A reader that only needs to hear that there is work
    /// bounds its buffer, as ``AutoSaveTileStore/pendingKeySignals()`` does.
    func events(
        bufferingPolicy: AsyncStream<Element>.Continuation.BufferingPolicy = .unbounded
    ) -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream<Element>.makeStream(bufferingPolicy: bufferingPolicy)
        let leave = join { element in continuation.yield(element) }
        continuation.onTermination = { _ in leave() }
        return stream
    }

    /// The same, each made a `Merged` and yielded to `continuation` as it is
    /// sent, for a reader of several feeds that needs their messages in the
    /// order they were sent. Two streams would not keep that order, because
    /// nothing says which one's reader is woken first.
    ///
    /// Returns what takes this feed's part out, for the reader to call when it
    /// stops: the continuation has one `onTermination`, which is the reader's
    /// to set.
    func events<Merged: Sendable>(
        into continuation: AsyncStream<Merged>.Continuation,
        as transform: @escaping @Sendable (Element) -> Merged
    ) -> @Sendable () -> Void {
        join { element in continuation.yield(transform(element)) }
    }

    /// Hands `element` to every current reader and returns at once, whether or
    /// not anybody is reading. Never under the lock, which a reader's leaving
    /// takes.
    func send(_ element: Element) {
        let current = readers.withLock { readers in Array(readers.values) }
        for deliver in current {
            deliver(element)
        }
    }

    /// How many readers have joined and not left. ``HikeOpenRequests`` and
    /// ``HomeScreenQuickActions`` keep what they are sent while there are none,
    /// and a suite waits here for a cancelled reader's stream to take itself out.
    var readerCount: Int {
        readers.withLock { readers in readers.count }
    }

    /// Takes on a reader, and returns what takes it out again.
    private func join(_ deliver: @escaping @Sendable (Element) -> Void) -> @Sendable () -> Void {
        let id = UUID()
        readers.withLock { readers in readers[id] = deliver }
        return { [weak self] in
            self?.readers.withLock { readers in readers[id] = nil }
        }
    }
}
