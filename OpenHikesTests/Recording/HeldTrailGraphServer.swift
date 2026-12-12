//
//  HeldTrailGraphServer.swift
//  OpenHikesTests
//
//  The trail graph's archive on the tile server, whole and with nothing in
//  it, whose answer for one region is held until the case lets it go: a
//  request still out as an area holding the region opens.
//
//  Its own file because two suites drive it: the trail maker's router over
//  downloaded ground, and the provider's dating of a region by its download.
//

import Foundation
@testable import OpenHikes
import Synchronization

/// Every square absent from a whole-world archive, and the request for one
/// of them held on a continuation, never a clock, so a loaded machine cannot
/// answer it first.
///
/// `final class` behind a `Mutex` rather than an actor, for the reason
/// ``StubTrailCellDatabase`` gives.
nonisolated final class HeldTrailGraphServer: TrailCellFetching, Sendable {
    private struct State {
        var requests = 0
        var isAsked = false
        var askedWaiters: [CheckedContinuation<Void, Never>] = []
        var isAnswering = false
        var held: [CheckedContinuation<Void, Never>] = []
    }

    private let name: String
    private let state = Mutex(State())

    /// - Parameter name: The square whose request is held.
    init(holding name: String) {
        self.name = name
    }

    /// How many requests were made, held or not.
    var requests: Int { state.withLock { $0.requests } }

    /// Returns once the held square has been asked for.
    func untilAsked() async {
        await withCheckedContinuation { continuation in
            let isAsked = state.withLock { state in
                if !state.isAsked { state.askedWaiters.append(continuation) }
                return state.isAsked
            }
            if isAsked { continuation.resume() }
        }
    }

    /// Lets the held request answer, and every later one through.
    func answer() {
        let held = state.withLock { state in
            state.isAnswering = true
            defer { state.held = [] }
            return state.held
        }
        held.forEach { $0.resume() }
    }

    @concurrent
    func fetch(cellsNamed names: [String]) async -> TrailCellFetch {
        state.withLock { $0.requests += 1 }
        if names.contains(name) {
            await withCheckedContinuation { continuation in
                let (waiters, passes) = state.withLock { state in
                    state.isAsked = true
                    defer { state.askedWaiters = [] }
                    if !state.isAnswering { state.held.append(continuation) }
                    return (state.askedWaiters, state.isAnswering)
                }
                waiters.forEach { $0.resume() }
                if passes { continuation.resume() }
            }
        }
        return TrailCellFetch(
            manifest: .complete,
            cells: Dictionary(uniqueKeysWithValues: names.map { ($0, TrailCellFetch.Cell.absent) })
        )
    }
}
