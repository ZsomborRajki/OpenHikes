//
//  HeldLineFetch.swift
//  OpenHikesTests
//
//  ``SelectedLine``'s fetch, held at one of its calls until the test opens
//  it, so that a read is still out while something else happens around it:
//  a tile drawn while a comparison waits, or a selection that moves on
//  before the read it started has landed.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization

nonisolated final class HeldLineFetch: Sendable {
    private let calls = Mutex(0)
    private let holding = Mutex(false)
    private let heldCall: Int
    private let isRead: Bool
    private let release = DispatchSemaphore(value: 0)

    var isHolding: Bool { holding.withLock(\.self) }

    /// - Parameters:
    ///   - heldCall: which call to hold, counting from one.
    ///   - isRead: whether it is held with the line read, which the store can
    ///     then lose, rather than before.
    init(holding heldCall: Int, onceRead isRead: Bool = false) {
        self.heldCall = heldCall
        self.isRead = isRead
    }

    func fetch(_ context: ModelContext, _ id: PersistentIdentifier) throws -> Hike? {
        let call = calls.withLock { count in
            count += 1
            return count
        }
        guard call == heldCall else { return try SelectedLine.fetchHike(context, id) }
        let read = isRead ? try SelectedLine.fetchHike(context, id) : nil
        _ = read?.route
        holding.withLock { $0 = true }
        release.wait()
        return try read ?? SelectedLine.fetchHike(context, id)
    }

    func open() { release.signal() }
}
