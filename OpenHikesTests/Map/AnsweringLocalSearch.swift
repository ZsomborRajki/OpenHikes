//
//  AnsweringLocalSearch.swift
//  OpenHikesTests
//
//  An `MKLocalSearch` that answers as MapKit does, without asking Apple: its
//  completion handler is called later, on the main queue, with a canned
//  response or error. It is a subclass rather than a stand-in, because what
//  it exists to exercise is MapKit's own `start()`: the async form Swift
//  imports from the completion handler, reached as the witness of
//  ``LocalSearching``. A stand-in written in Swift brings its own witness,
//  which hops back where MapKit's did not (`LocalSearchRun.swift`). Shared by
//  ``LocalSearchRunTests`` and ``TrailStopSearchRunTests``.
//

import MapKit

/// Answers the first `start` with what it was built with, and never reaches
/// MapKit's servers. `nonisolated` because the members it overrides are, and
/// this target defaults to the main actor.
nonisolated final class AnsweringLocalSearch: MKLocalSearch, @unchecked Sendable {
    private let items: [MKMapItem]
    private let failure: (any Error)?

    init(items: [MKMapItem] = [], failure: (any Error)? = nil) {
        self.items = items
        self.failure = failure
        super.init(request: MKLocalSearch.Request())
    }

    override func start(
        completionHandler: @escaping @MainActor @Sendable (MKLocalSearch.Response?, (any Error)?) -> Void
    ) {
        DispatchQueue.main.async {
            if let failure = self.failure {
                completionHandler(nil, failure)
            } else {
                completionHandler(CannedSearchResponse(items: self.items), nil)
            }
        }
    }
}

/// A response holding the items it was given.
nonisolated private final class CannedSearchResponse: MKLocalSearch.Response {
    private let items: [MKMapItem]

    init(items: [MKMapItem]) {
        self.items = items
        super.init()
    }

    override var mapItems: [MKMapItem] { items }
}
