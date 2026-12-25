//
//  RootNavigationRequest.swift
//  OpenHikes
//
//  What asks the root view to navigate from outside the view tree, read in one
//  loop and in the order it was sent.
//
//  The order matters across the feeds: *Make a Trail* and then a saved route's
//  tap must end on the route, because opening the maker clears the selection
//  and replaces the sheet. Neither a task for each feed's stream nor
//  `AsyncAlgorithms.merge` keeps it, because each stream's reader is woken as
//  the executor gets to it: measured, `merge` opened the hike first in nearly
//  every run. So every feed yields to one stream as it sends
//  (``EventFeed/events(into:as:)``).
//

import Foundation

/// One thing the root view is asked to do.
nonisolated enum RootNavigationRequest: Equatable, Sendable {
    /// A recording or a walk ended.
    case ending(ActivityEnding)
    /// Open this link, as a widget's tap would: see ``HikeOpenRequests``.
    case hike(URL)
    /// Let go of this hike, which another device deleted: see
    /// ``OpenHikesModel/hikesFoundGone``.
    case hikeGone(UUID)
    /// Open the trail maker.
    case maker
    /// Open *Add Place*.
    case place
    /// Do what was chosen on the app's icon.
    case quickAction(HomeScreenQuickAction)
}

extension RootNavigationRequest {
    /// Hands `handle` every request in the order it was sent, until the reading
    /// task is cancelled. Every feed is joined before the first is read, so
    /// what is sent meanwhile still arrives.
    ///
    /// `join` hands each feed the stream's continuation, and returns what takes
    /// each out again.
    static func read(
        joining join: (AsyncStream<Self>.Continuation) -> [@Sendable () -> Void],
        handle: (Self) -> Void
    ) async {
        let (requests, continuation) = AsyncStream<Self>.makeStream()
        let leaves = join(continuation)
        // As the task is cancelled, and not once it has run again: until then
        // ``HikeOpenRequests`` would hand a request to a view that is gone.
        continuation.onTermination = { _ in
            for leave in leaves {
                leave()
            }
        }
        for await request in requests {
            handle(request)
        }
    }
}
