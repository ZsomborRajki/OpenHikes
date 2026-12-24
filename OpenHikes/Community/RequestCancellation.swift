//
//  RequestCancellation.swift
//  OpenHikes
//
//  Whether an error is this app stopping its own request and not a service
//  refusing it. A search that is superseded cancels its requests in mid-flight,
//  and a cancellation is neither an outage nor an answer.
//
//  Three spellings, and every one has to be read:
//
//  - `CancellationError`, from Swift concurrency, for a task cancelled before
//    it reached the wire.
//  - `URLError(.cancelled)`, from `URLSession`.
//  - `CKError(.operationCancelled)`, from CloudKit.
//
//  ``CloudKitCommunityTransport`` rethrows CloudKit's as a `CancellationError`,
//  so a caller of a ``CommunityTransporting`` can catch that. Not the one an
//  upload's save ends in, which may have come too late to stop it
//  (``CommunityUnansweredUpload``).
//

import CloudKit
import Foundation

/// Whether an error is a cancellation, however it is spelled.
nonisolated enum RequestCancellation {
    /// Whether `error` is this app stopping its own request (see this file's
    /// header).
    static func covers(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        if (error as? URLError)?.code == .cancelled { return true }
        return (error as? CKError)?.code == .operationCancelled
    }
}
