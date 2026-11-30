//
//  CommonsProgressRecorder.swift
//  OpenHikesTests
//
//  What a preview would have been told about a route's Commons photographs
//  on the way, written down in the order it was heard — see
//  ``CommonsRouteProgress``. Shared by the suites about the source that makes
//  the reports and the transport that passes them on.
//

@testable import OpenHikes
import Synchronization

/// `final class` behind a `Mutex` for the reason the suites' stub services
/// are one: the reports arrive off the main actor.
nonisolated final class CommonsProgressRecorder: @unchecked Sendable {
    private let heard = Mutex<[CommonsRouteProgress]>([])

    var reports: [CommonsRouteProgress] { heard.withLock { $0 } }

    var progress: @Sendable (CommonsRouteProgress) async -> Void {
        { [self] report in heard.withLock { $0.append(report) } }
    }
}
