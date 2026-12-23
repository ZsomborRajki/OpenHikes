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
//  requests, and nothing is kept for a reader that is not there yet.
//  ``EventFeed`` says why.
//

import Foundation
import OpenHikesShared

@MainActor
final class HikeOpenRequests {
    private let feed = EventFeed<URL>()

    init() {
        // Nothing pending.
    }

    /// The requests made from now on, for one reader.
    func links() -> AsyncStream<URL> {
        feed.events()
    }

    /// The same requests, yielded to a reader of several feeds: see
    /// ``EventFeed/events(into:as:)``.
    func links<Merged: Sendable>(
        into continuation: AsyncStream<Merged>.Continuation,
        as transform: @escaping @Sendable (URL) -> Merged
    ) -> @Sendable () -> Void {
        feed.events(into: continuation, as: transform)
    }

    /// Asks for `hikeID` to be opened, as though its widget had been tapped.
    func open(hikeID: UUID) {
        guard let url = TrailWidgetDeepLink.url(hikeID: hikeID) else { return }
        feed.send(url)
    }

    /// Asks for the live recording's screen, as though the widget showing it
    /// had been tapped.
    func openRecording() {
        guard let url = TrailWidgetDeepLink.recordingURL() else { return }
        feed.send(url)
    }
}
