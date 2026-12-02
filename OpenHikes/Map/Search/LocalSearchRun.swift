//
//  LocalSearchRun.swift
//  OpenHikes
//
//  One `MKLocalSearch` that stops when the task awaiting it is cancelled.
//
//  `MKLocalSearch.start()` is the async form Swift imports from a
//  completion-handler API, and it does not pass Swift cancellation on to
//  MapKit: cancelling the task that awaits it only discards the answer, and the
//  request still runs to the end and counts against the app's search throttle.
//  So a sheet closed mid-search, or suggestions tapped one after another,
//  stacked up requests a later search could be refused for. The cancellation
//  handler here calls the search's own `cancel()`, as
//  `DirectionsTrailLegRouter.calculate` does for `MKDirections`.
//
//  `LocalSearching` is the seam: a hosted suite may not reach MapKit, so a
//  suite hands in a search that holds its answer and records `cancel()`.
//
//  `start()` is `@concurrent` because MapKit's is. Left plain, approachable
//  concurrency made the requirement `nonisolated(nonsending)`, so a
//  main-actor caller does not hop back after it, and the witness MapKit's
//  imported method gets does not hop back either. The caller carried on
//  wherever MapKit's answer resumed it, a background thread, and the map
//  sheet's search crashed on its next main-actor check
//  (`SheetPresentation.makeRoomForTheMap()`, in 1.7.4), having already
//  written to the map and the weather off the main thread. Measured on
//  Swift 6.4.2, and held by `LocalSearchRunTests`.
//

import MapKit

/// A local search that can be started once and cancelled: what
/// `MKLocalSearch` already is.
nonisolated protocol LocalSearching: AnyObject {
    @concurrent
    func start() async throws -> MKLocalSearch.Response
    func cancel()
}

nonisolated extension MKLocalSearch: LocalSearching {}

nonisolated extension LocalSearching {
    /// Starts the search, and cancels it when the awaiting task is cancelled.
    func startCancellingWithTask() async throws -> MKLocalSearch.Response {
        let handle = LocalSearchHandle(search: self)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await handle.search.start()
        } onCancel: {
            handle.search.cancel()
        }
    }
}

/// `cancel()` is designed to interrupt the search's asynchronous request; the
/// immutable handle lets the cancellation handler reach that same object.
nonisolated private struct LocalSearchHandle: @unchecked Sendable {
    let search: any LocalSearching
}
