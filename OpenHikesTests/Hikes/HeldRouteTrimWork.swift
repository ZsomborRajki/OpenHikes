//
//  HeldRouteTrimWork.swift
//  OpenHikesTests
//
//  What a visit to *Edit Route* works out off the main actor, done as the app
//  does it, with every answer held back until a suite lets it go: so a load can
//  land between a question and its answer.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Synchronization

nonisolated final class HeldRouteTrimWork: Sendable {
    private struct State {
        var waiting: [CheckedContinuation<Void, Never>] = []
        /// Let go before they came, so that an answer later than a test waits
        /// for fails that test and does not hang it.
        var passes = 0
    }

    private let state = Mutex(State())

    /// How many answers are worked out and held.
    var heldCount: Int { state.withLock { $0.waiting.count } }

    /// For ``RouteTrimSession/measure``.
    @concurrent
    func measure(
        _ sources: RouteEditSources,
        under assembly: RouteAssembly?,
        steps: [RouteStep]
    ) async throws -> RouteTrimLine {
        let line = try await RouteTrimLine.measuring(sources, under: assembly, steps: steps)
        await hold()
        return line
    }

    /// For ``RouteTrimSession/edit``.
    @concurrent
    func edit(_ work: @Sendable () -> EditedLine?) async -> EditedLine? {
        let edited = work()
        await hold()
        return edited
    }

    /// Lets the answer held longest go, or the next to come.
    func letOneGo() {
        let first: CheckedContinuation<Void, Never>? = state.withLock { held in
            guard held.waiting.isEmpty else { return held.waiting.removeFirst() }
            held.passes += 1
            return nil
        }
        first?.resume()
    }

    private func hold() async {
        await withCheckedContinuation { continuation in
            let passes = state.withLock { held in
                guard held.passes > 0 else {
                    held.waiting.append(continuation)
                    return false
                }
                held.passes -= 1
                return true
            }
            if passes { continuation.resume() }
        }
    }
}
