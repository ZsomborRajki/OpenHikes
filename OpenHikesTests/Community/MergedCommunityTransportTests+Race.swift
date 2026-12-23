//
//  MergedCommunityTransportTests+Race.swift
//  OpenHikesTests
//
//  The rule for which half goes up early, asked of both searches: what the
//  half that lands second may still do, and what a cancelled search cancels.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

extension MergedCommunityTransportTests {
    /// The two questions both halves are asked.
    enum Search: CaseIterable {
        case area
        case title

        func answer(
            _ merged: Merged,
            firstHalf: @escaping @Sendable ([CommunityListing]) async -> Void = { _ in /* not watched */ }
        ) async throws -> CommunityNearbyAnswer {
            switch self {
            case .area:
                try await MergedCommunityTransportTests.answer(merged, firstHalf: firstHalf)
            case .title:
                try await merged.transport.listings(
                    matching: "wimbach",
                    near: MergedCommunityTransportTests.area,
                    limit: MergedCommunityTransportTests.page,
                    excluding: [],
                    firstHalf: firstHalf
                )
            }
        }
    }

    private static var wimbach: CuratedTrail {
        trail(Relation.wimbach, named: "Wimbachgries", metersNorth: Offset.nearest)
    }

    /// The answer to `search`, and what went up before it, with whichever half
    /// waits on `executor` certain to land second.
    private static func run(
        _ search: Search,
        _ merged: Merged,
        on executor: QuietExecutor
    ) async throws -> (early: [[String]], answer: [String]) {
        let early = Mutex<[[String]]>([])
        let answer = try await withTaskExecutorPreference(executor) {
            try await search.answer(merged) { rows in
                early.withLock { $0.append(rows.map(\.id)) }
            }
        }
        return (early.withLock { $0 }, answer.listings.map(\.id))
    }

    /// The trail has its line, so only CloudKit having landed keeps it back.
    @Test(
        "trails that land after an empty or a failed CloudKit wait for the answer",
        .timeLimit(.minutes(1)),
        arguments: Search.allCases,
        [.success([]), .failure(.unreachable)] as [Result<[CommunityListing], CommunityFailure>]
    )
    func trailsLandingSecondAreNotHandedUp(
        search: Search,
        cloudKit: Result<[CommunityListing], CommunityFailure>
    ) async throws {
        let merged = Self.merged(curated: [Self.wimbach])
        merged.cloudKit.listingsResult = cloudKit
        let executor = QuietExecutor()
        merged.overpass.beforeListingsReturn = { await executor.quiet() }
        merged.overpass.beforeTitleReturn = { await executor.quiet() }

        let (early, answer) = try await Self.run(search, merged, on: executor)

        #expect(early.isEmpty)
        #expect(answer == [CommunityIdentity.curated(relationID: Relation.wimbach)])
    }

    @Test(
        "published hikes that land after trails with no rows are still handed up",
        .timeLimit(.minutes(1)),
        arguments: [
            (.area, .success([])), (.area, .failure(.rateLimited(retryAfter: 60))), (.title, .success([])),
        ] as [(Search, Result<[CuratedTrail], TrailGraphProviderError>)]
    )
    func publishedLandingSecondIsHandedUp(
        search: Search,
        nearby: Result<[CuratedTrail], TrailGraphProviderError>
    ) async throws {
        let merged = Self.merged(published: [Self.published("listing-a", metersNorth: Offset.near)])
        merged.overpass.nearbyResult = nearby
        let executor = QuietExecutor()
        merged.cloudKit.beforeListingsReturn = { await executor.quiet() }

        let (early, answer) = try await Self.run(search, merged, on: executor)

        #expect(early == [["listing-a"]])
        #expect(answer == ["listing-a"])
    }

    /// Both halves are held until the search has been cancelled, and say
    /// whether they were cancelled with it.
    @Test(
        "cancelling a search cancels both halves",
        .timeLimit(.minutes(1)),
        arguments: Search.allCases
    )
    func cancellationReachesBothHalves(search: Search) async {
        let merged = Self.merged()
        merged.cloudKit.listingsCancelled = true
        let cancelled = AsyncGate()
        let heard = Mutex<[String: Bool]>([:])
        let entered = Mutex(0)
        let hold: @Sendable (String) async -> Void = { half in
            entered.withLock { $0 += 1 }
            await cancelled.wait()
            heard.withLock { $0[half] = Task.isCancelled }
        }
        merged.cloudKit.beforeListingsReturn = { await hold("published") }
        merged.overpass.beforeListingsReturn = { await hold("curated") }
        merged.overpass.beforeTitleReturn = { await hold("curated") }

        let request = Task { try await search.answer(merged) }
        await settleDelegateHop { entered.withLock { $0 } == 2 }
        request.cancel()
        await cancelled.open()

        await #expect(throws: CancellationError.self) { try await request.value }
        #expect(heard.withLock { $0 } == ["published": true, "curated": true])
    }
}

/// Runs everything on one queue and knows when nothing is left to run, which is
/// when the half that did not wait has landed and been dealt with.
nonisolated private final class QuietExecutor: TaskExecutor {
    private struct State {
        var pending = 0
        var waiter: CheckedContinuation<Void, Never>?
    }

    private let queue = DispatchQueue(label: "MergedCommunityTransportTests.quiet")
    private let state = Mutex(State())

    func enqueue(_ job: consuming ExecutorJob) {
        let unowned = UnownedJob(job)
        state.withLock { $0.pending += 1 }
        queue.async {
            unowned.runSynchronously(on: self.asUnownedTaskExecutor())
            let waiter = self.state.withLock { state -> CheckedContinuation<Void, Never>? in
                state.pending -= 1
                guard state.pending == 0 else { return nil }
                defer { state.waiter = nil }
                return state.waiter
            }
            waiter?.resume()
        }
    }

    /// Suspends the caller, which has to be running here, until every other
    /// task here is suspended or done.
    func quiet() async {
        await withCheckedContinuation { continuation in
            state.withLock { $0.waiter = continuation }
        }
    }
}
