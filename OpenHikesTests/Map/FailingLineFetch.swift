//
//  FailingLineFetch.swift
//  OpenHikesTests
//
//  ``SelectedLine``'s fetch, failing at the calls a test names. A real store
//  does not fail a fetch on demand.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization

/// ``SelectedLine``'s fetch, throwing at the calls it was told to, counting
/// from one, and the store's own answer at every other — held, at the call
/// it was told to hold, until the test opens it, as ``HeldLineFetch`` holds.
nonisolated final class FailingLineFetch: Sendable {
    private struct Failure: Error {}

    private let calls = Mutex(0)
    private let failsAll = Mutex(false)
    private let failing: Set<Int>
    private let heldCall: Int?
    private let release = DispatchSemaphore(value: 0)

    init(failing: Set<Int>, holding heldCall: Int? = nil) {
        self.failing = failing
        self.heldCall = heldCall
    }

    var count: Int { calls.withLock { $0 } }

    func fetch(_ context: ModelContext, _ id: PersistentIdentifier) throws -> Hike? {
        let call = calls.withLock { count in
            count += 1
            return count
        }
        if call == heldCall { release.wait() }
        if failing.contains(call) || failsAll.withLock({ $0 }) { throw Failure() }
        return try SelectedLine.fetchHike(context, id)
    }

    func open() { release.signal() }

    /// Whether every call from here on fails, for a test that cannot count
    /// them because a store watch asks as well.
    func fail(_ isFailing: Bool) { failsAll.withLock { $0 = isFailing } }
}
