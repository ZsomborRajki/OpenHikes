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
    private let waiting = Mutex<[CheckedContinuation<Void, Never>]>([])

    /// How many answers are worked out and held.
    var heldCount: Int { waiting.withLock { $0.count } }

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

    /// Lets the answer held longest go.
    func letOneGo() {
        waiting.withLock { $0.isEmpty ? nil : $0.removeFirst() }?.resume()
    }

    private func hold() async {
        await withCheckedContinuation { continuation in
            waiting.withLock { $0.append(continuation) }
        }
    }
}
