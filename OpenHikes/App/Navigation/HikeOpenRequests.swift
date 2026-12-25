//
//  HikeOpenRequests.swift
//  OpenHikes
//
//  How something outside the view tree, such as an App Intent, asks for a hike
//  to be opened.
//
//  A request is a ``TrailWidgetDeepLink`` URL rather than a hike's id, so that
//  it takes the one path a widget's tap does, which knows about a hike already
//  on screen, one being recorded and one deleted since.
//
//  It is an event rather than state: the same hike asked for twice is two
//  requests. The last one made with no reader is kept for the first to come,
//  because the system may launch the process only to run an intent, with no view
//  to read it. In memory alone, so that no later launch acts on it.
//

import Foundation
import OpenHikesShared

@MainActor
final class HikeOpenRequests {
    private let feed = EventFeed<URL>()
    /// The last request made while nobody read them, and whether it still holds.
    private var kept: (url: URL, holds: @MainActor () -> Bool)?

    /// The request kept, once and only if it still holds, and then each one as
    /// it is made, yielded to a reader of several feeds: see
    /// ``EventFeed/events(into:as:)``.
    func links<Merged: Sendable>(
        into continuation: AsyncStream<Merged>.Continuation,
        as transform: @escaping @Sendable (URL) -> Merged
    ) -> @Sendable () -> Void {
        if let kept, kept.holds() {
            continuation.yield(transform(kept.url))
        }
        kept = nil
        return feed.events(into: continuation, as: transform)
    }

    /// Asks for `hikeID` to be opened, as though its widget had been tapped.
    ///
    /// - Parameter holds: asked only of a request that had to be kept, as it is
    ///   handed over, which can be hours later.
    func open(hikeID: UUID, keptWhile holds: @escaping @MainActor () -> Bool = { true }) {
        guard let url = TrailWidgetDeepLink.url(hikeID: hikeID) else { return }
        send(url, keptWhile: holds)
    }

    /// Asks for the live recording's screen, as though the widget showing it
    /// had been tapped.
    func openRecording() {
        guard let url = TrailWidgetDeepLink.recordingURL() else { return }
        send(url) { true }
    }

    /// Lets go of the request kept, for a link the hiker opened the app with,
    /// which is newer and can arrive before or after the first reader.
    func forgetKept() {
        kept = nil
    }

    private func send(_ url: URL, keptWhile holds: @escaping @MainActor () -> Bool) {
        if feed.readerCount == 0 {
            kept = (url, holds)
        } else {
            feed.send(url)
        }
    }
}
