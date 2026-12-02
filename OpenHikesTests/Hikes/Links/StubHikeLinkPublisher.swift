//
//  StubHikeLinkPublisher.swift
//  OpenHikesTests
//
//  A publisher that saves nothing anywhere: it keeps the records it holds
//  in memory, says in what order it was asked to save and delete them, and
//  can hold a save open until a suite lets it finish.
//

import Foundation
@testable import OpenHikes
import Synchronization

nonisolated final class StubHikeLinkPublisher: HikeLinkPublishing {
    /// What the publisher did, in order.
    enum Event: Equatable, Sendable {
        /// A save that landed.
        case published(String)
        case withdrew([String])
    }

    private struct State {
        var events: [Event] = []
        var live: Set<String> = []
    }

    private let state = Mutex(State())
    private let accountFailure: HikeLinkFailure?
    private let publishFailure: HikeLinkFailure?
    private let withdrawFailure: HikeLinkFailure?
    private let gate: HikeLinkPublishGate?

    init(
        accountFailure: HikeLinkFailure? = nil,
        publishFailure: HikeLinkFailure? = nil,
        withdrawFailure: HikeLinkFailure? = nil,
        gate: HikeLinkPublishGate? = nil
    ) {
        self.accountFailure = accountFailure
        self.publishFailure = publishFailure
        self.withdrawFailure = withdrawFailure
        self.gate = gate
    }

    var events: [Event] { state.withLock(\.events) }

    /// The ids of the saves that landed, in order.
    var published: [String] {
        events.compactMap { event in
            if case .published(let linkID) = event { return linkID }
            return nil
        }
    }

    /// The ids of every delete asked for, a list a call.
    var withdrawn: [[String]] {
        events.compactMap { event in
            if case .withdrew(let linkIDs) = event { return linkIDs }
            return nil
        }
    }

    /// Takes a record down behind the app's back, as a reviewer or another
    /// device would.
    func takeDown(_ linkID: String) {
        state.withLock { _ = $0.live.remove(linkID) }
    }

    @concurrent
    func checkAccount() async throws(HikeLinkFailure) {
        if let accountFailure { throw accountFailure }
    }

    @concurrent
    func publish(_: Data, as linkID: String) async throws(HikeLinkFailure) {
        await gate?.arrive()
        if let publishFailure { throw publishFailure }
        state.withLock { state in
            state.events.append(.published(linkID))
            state.live.insert(linkID)
        }
    }

    @concurrent
    func exists(_ linkID: String) async -> Bool {
        state.withLock { $0.live.contains(linkID) }
    }

    @concurrent
    func withdraw(_ linkIDs: [String]) async -> HikeLinkWithdrawal {
        state.withLock { state in
            state.events.append(.withdrew(linkIDs))
            guard withdrawFailure == nil else { return }
            state.live.subtract(linkIDs)
        }
        if let withdrawFailure { return HikeLinkWithdrawal(gone: [], failure: withdrawFailure) }
        return HikeLinkWithdrawal(gone: Set(linkIDs))
    }
}

/// Holds a save open: a suite waits for the save to arrive, does what it
/// came to do, then lets the save go on.
actor HikeLinkPublishGate {
    private var hasArrived = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var isOpen = false
    private var release: CheckedContinuation<Void, Never>?

    /// Called by the save: waits for ``open()``.
    func arrive() async {
        hasArrived = true
        arrival?.resume()
        arrival = nil
        guard !isOpen else { return }
        await withCheckedContinuation { release = $0 }
    }

    /// Waits until a save is being held.
    func waitForArrival() async {
        guard !hasArrived else { return }
        await withCheckedContinuation { arrival = $0 }
    }

    /// Lets the held save, and every later one, go on.
    func open() {
        isOpen = true
        release?.resume()
        release = nil
    }
}
