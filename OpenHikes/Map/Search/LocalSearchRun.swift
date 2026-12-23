//
//  LocalSearchRun.swift
//  OpenHikes
//
//  One `MKLocalSearch` that stops when the task awaiting it is cancelled.
//
//  MapKit's `start()` does not pass Swift cancellation on: a cancelled task
//  only discards the answer, while the request runs to its end and counts
//  against the app's search throttle. So the cancellation handler here calls
//  the search's own `cancel()`.
//
//  `start()` is `@concurrent` because MapKit's is. Left plain, approachable
//  concurrency makes the requirement `nonisolated(nonsending)`, so a main-actor
//  caller does not hop back after it, and neither does the witness MapKit's
//  imported method gets. The caller then carries on on a background thread, and
//  crashes at its next main-actor check. Measured on Swift 6.4.2, and held by
//  `LocalSearchRunTests`.
//

import MapKit

/// The seam for a suite, which may not reach MapKit.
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

/// `cancel()` is meant to interrupt a request under way, so the cancellation
/// handler may reach the same object.
nonisolated private struct LocalSearchHandle: @unchecked Sendable {
    let search: any LocalSearching
}
