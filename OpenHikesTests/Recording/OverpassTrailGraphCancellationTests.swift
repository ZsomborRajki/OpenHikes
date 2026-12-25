//
//  OverpassTrailGraphCancellationTests.swift
//  OpenHikesTests
//
//  What happens to a shared Overpass download when one of the callers waiting
//  on it gives up. Split from `OverpassTrailGraphProviderTests.swift` so
//  neither suite outgrows the type-body limit.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

/// How one caller's wait ended, observed without awaiting it.
///
/// A test awaiting the caller's task directly would, against a caller that
/// never comes back, sit there until the time limit — and an uncancellable
/// `Task.value` may not even let that limit end the test. Recording the
/// outcome lets `waitFor` give up with a failure instead, and the transport is
/// then released so a broken run still unwinds.
private actor CallerOutcome {
    private(set) var hasFinished = false
    private(set) var wasCancelled = false

    func record(_ work: @Sendable () async throws -> Void) async {
        do {
            try await work()
        } catch is CancellationError {
            wasCancelled = true
        } catch {
            // Any other failure is still a finish; `wasCancelled` tells them apart.
        }
        hasFinished = true
    }
}

@Suite("Overpass trail graph cancellation")
struct OverpassTrailGraphCancellationTests {
    @Test(
        "cancelling the last waiter stops the download and caches nothing",
        .timeLimit(.minutes(1))
    )
    func cancellationStopsTheDownload() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "trail-graph-cancel-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }
        let requests = CancellableRequestGate()
        let provider = Self.provider(in: directory, waitingAt: requests)
        let coordinate = CLLocationCoordinate2D(
            latitude: 47.63,
            longitude: 12.86
        )
        let region = try #require(provider.region(containing: coordinate))

        let prefetch = Task { try await provider.prefetch(around: coordinate) }
        await settleDelegateHop(until: "the request to go out") { await requests.startedCount == 1 }
        await settleDelegateHop(until: "the caller to wait on the download") {
            await provider.waiterCount(for: region) == 1
        }

        prefetch.cancel()
        let result = await prefetch.result
        await settleDelegateHop(until: "the request to hear of it") { await requests.cancelledCount == 1 }

        #expect(throws: (any Error).self) { try result.get() }
        #expect(await requests.completedCount == 0)
        #expect(await provider.waiterCount(for: region) == 0)
        // The write and the cache trim behind it are what used to run after
        // the hiker stopped recording; nothing reached the disk at all.
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(await provider.isKept(around: coordinate) == false)
    }

    @Test(
        "one caller giving up leaves the other's shared download running",
        .timeLimit(.minutes(1))
    )
    func cancellationIsReferenceCounted() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "trail-graph-shared-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }
        let requests = CancellableRequestGate()
        let provider = Self.provider(in: directory, waitingAt: requests)
        let coordinate = CLLocationCoordinate2D(
            latitude: 47.63,
            longitude: 12.86
        )
        let region = try #require(provider.region(containing: coordinate))

        let abandonedOutcome = CallerOutcome()
        let abandoned = Task {
            await abandonedOutcome.record { try await provider.prefetch(around: coordinate) }
        }
        let kept = Task { try await provider.prefetch(around: coordinate) }
        await settleDelegateHop(until: "both callers to wait on the download") {
            await provider.waiterCount(for: region) == 2
        }

        abandoned.cancel()
        // The abandoned caller has to come back while the download it shared
        // is still held open. Waiting for it after the release would pass
        // against a caller stuck until the other one's download finished,
        // which is the bug: Stop's budget would then be somebody else's.
        await settleDelegateHop(until: "the abandoned caller to finish") { await abandonedOutcome.hasFinished }
        #expect(await abandonedOutcome.wasCancelled)
        #expect(await requests.completedCount == 0)
        #expect(await provider.waiterCount(for: region) == 1)

        await requests.release()
        try await kept.value

        #expect(await requests.startedCount == 1)
        #expect(await requests.cancelledCount == 0)
        #expect(await requests.completedCount == 1)
        #expect(try cachedFileCount(in: directory) == 1)
        let graph = try await provider.cachedGraph(covering: [coordinate])
        #expect(graph?.edges.count == 1)
    }

    /// The shape of `HikeRecorder.downloadTrailGraph`: a prefetch raced
    /// against Stop's budget in a task group, which cancels the loser and then
    /// waits for it. Here the prefetch shares its region with another caller
    /// that still wants it, so cancelling it must not mean waiting for that
    /// caller's download. The budget timer is a gate the test opens, not a
    /// duration.
    @Test(
        "Stop's budget race ends while another caller keeps the shared download",
        .timeLimit(.minutes(1))
    )
    func budgetRaceDoesNotWaitForTheSharedDownload() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "trail-graph-budget-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }
        let requests = CancellableRequestGate()
        let provider = Self.provider(in: directory, waitingAt: requests)
        let coordinate = CLLocationCoordinate2D(
            latitude: 47.63,
            longitude: 12.86
        )
        let region = try #require(provider.region(containing: coordinate))

        let kept = Task { try await provider.prefetch(around: coordinate) }
        await settleDelegateHop(until: "the caller to wait on the download") {
            await provider.waiterCount(for: region) == 1
        }

        let budget = TestGate()
        let stopOutcome = CallerOutcome()
        let stop = Task {
            await stopOutcome.record {
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { await budget.wait() }
                    group.addTask { try? await provider.prefetch(around: coordinate) }
                    await group.next()
                    group.cancelAll()
                }
            }
        }
        await settleDelegateHop(until: "Stop's prefetch to join the download") {
            await provider.waiterCount(for: region) == 2
        }

        budget.open()
        await settleDelegateHop(until: "Stop's task group to exit") { await stopOutcome.hasFinished }
        #expect(await requests.completedCount == 0)
        #expect(await requests.cancelledCount == 0)
        #expect(await provider.waiterCount(for: region) == 1)

        await requests.release()
        try await kept.value
        await stop.value

        #expect(await requests.startedCount == 1)
        #expect(await requests.completedCount == 1)
        #expect(try cachedFileCount(in: directory) == 1)
    }

    /// A provider whose every request waits at `gate` for its answer.
    private static func provider(
        in directory: URL,
        waitingAt gate: CancellableRequestGate
    ) -> OverpassTrailGraphProvider {
        OverpassTrailGraphProvider(
            directory: directory,
            transport: { _ in
                try await gate.pass()
                let route = Data(OverpassGraphFixture.alpineRoute.utf8)
                return OverpassHTTPResponse(data: route, statusCode: 200, headers: [:])
            }
        )
    }

    private func cachedFileCount(in directory: URL) throws -> Int {
        try FileManager.default
            .contentsOfDirectory(atPath: directory.path)
            .count { $0.hasSuffix(".json") }
    }
}
