//
//  HikeOpenRequests+Links.swift
//  OpenHikesTests
//
//  The requests as a stream of their own, for a ``FeedReader``.
//

import Foundation
@testable import OpenHikes

extension HikeOpenRequests {
    /// The request kept and those made from now on, through the door the app
    /// reads them by.
    func links() -> AsyncStream<URL> {
        let (stream, continuation) = AsyncStream<URL>.makeStream()
        let leave = links(into: continuation) { $0 }
        continuation.onTermination = { _ in leave() }
        return stream
    }
}
