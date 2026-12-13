//
//  RequestCancellation.swift
//  OpenHikes
//
//  Whether an error is this app stopping its own request rather than a
//  service refusing it.
//
//  A superseded search cancels every half of itself mid-flight, and a hiker
//  panning across a valley supersedes several. Each half's request is stopped
//  by whatever it was waiting on, and each of those spells the stop its own
//  way, so a check that reads only one spelling turns the others into
//  failures: logged at error level, reported as an outage, or answered from
//  what a device kept as though the service had not answered.
//
//  Three spellings, and every one has to be read:
//
//  - Swift concurrency throws `CancellationError` for a task cancelled before
//    it reached the wire.
//  - `URLSession` throws `URLError(.cancelled)` for one cancelled on it, which
//    is what a pan during an Overpass geometry pass or a Commons geosearch
//    actually produces.
//  - CloudKit throws `CKError(.operationCancelled)` for an operation the
//    task's cancellation stopped, which is what a pan during the published
//    half of a search produces.
//
//  None of them is anything to tell the hiker about, and none of them is an
//  answer. ``CloudKitCommunityTransport`` rethrows the last two as a
//  `CancellationError`, so a caller of a ``CommunityTransporting`` can catch
//  that; everything closer to the wire asks this.
//

import CloudKit
import Foundation

/// Whether an error is a cancellation, in any of the spellings a request can
/// arrive with one.
nonisolated enum RequestCancellation {
    /// Whether `error` is this app stopping its own request.
    ///
    /// See the file header for the three spellings and where each comes from.
    static func covers(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        if (error as? URLError)?.code == .cancelled { return true }
        return (error as? CKError)?.code == .operationCancelled
    }
}
