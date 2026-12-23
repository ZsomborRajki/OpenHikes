//
//  HikeIntentLibrarySweepTests.swift
//  OpenHikesTests
//
//  The read under the launch sweep: every finished hike, as the reports Spotlight
//  and the App Group's catalogue are built from. Where it runs is asserted through
//  the coordinator's read seam, not a stopwatch: the fetch records its thread, and
//  the projection into reports runs after it in the same context.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing

@Suite("Hike intent library sweep")
final class HikeIntentLibrarySweepTests {
    private struct ReadFailure: Error {}

    nonisolated final class FetchLog: Sendable {
        private let threads = Mutex<[Bool]>([])

        var ranOnMainThread: [Bool] { threads.withLock { $0 } }

        func record() {
            threads.withLock { $0.append(Thread.isMainThread) }
        }
    }

    private let container: ModelContainer
    private let context: ModelContext
    // periphery:ignore - as in `HikeIntentCoordinatorTests`.
    private var recorder: HikeRecorder?
    private let now = Date(timeIntervalSince1970: 1_757_000_000)

    init() throws {
        container = try Fixture.modelContainer()
        context = ModelContext(container)
    }

    /// The caller is the main actor itself, so a read that stays on its caller's
    /// executor fails.
    @Test("the whole-library read leaves the main thread, even for a main-actor caller")
    func theLibraryIsReadOffTheMainThread() async throws {
        // `pthread_main_np`, because Swift makes `Thread.isMainThread` unavailable
        // from an `async` context.
        #expect(pthread_main_np() != 0, "the bug needs a main-actor caller to reproduce")
        try insertHike(title: "Thumsee Loop")
        let log = FetchLog()
        let reads = LibraryTotalsSweep.Reads(
            hikes: { context in
                log.record()
                return try LibraryTotalsSweep.Reads.store.hikes(context)
            },
            walks: LibraryTotalsSweep.Reads.store.walks
        )

        let reports = try await coordinator(reading: reads).finishedHikes()

        #expect(reports.map(\.title) == ["Thumsee Loop"])
        #expect(log.ranOnMainThread == [false])
    }

    @Test("the read is the finished hikes, newest first, each timed by its route's stamps")
    func theReadIsTheFinishedHikesNewestFirst() async throws {
        try insertHike(title: "Older", daysAgo: 3, clockSeconds: 3600)
        try insertHike(title: "Being walked now", daysAgo: 0) { $0.isRecording = true }
        try insertHike(title: "Newest", daysAgo: 1, clockSeconds: nil)
        try insertHike(title: "Middle", daysAgo: 2, clockSeconds: 5400)

        let reports = try await coordinator().finishedHikes()

        #expect(reports.map(\.title) == ["Newest", "Middle", "Older"])
        #expect(reports.map(\.duration) == [nil, 5400, 3600])
    }

    /// The route is external storage, decoded whole. It is swapped here for an
    /// unstamped copy behind ``Hike/replaceRoute(with:)``'s back, which nothing in
    /// the app can do, so a report that read it would come back with no clock.
    @Test("a report's clock is the one its row stores, not one read off the route")
    func theClockIsReadOffTheRow() async throws {
        try insertHike(title: "Thumsee Loop", clockSeconds: 3600) { hike in
            let unstamped = hike.route.map { point in
                var copy = point
                copy.timestamp = nil
                return copy
            }
            hike.setValue(forKey: \.route, to: unstamped)
        }

        let reports = try await coordinator().finishedHikes()

        #expect(reports.map(\.duration) == [3600])
    }

    /// An empty answer would replace the catalogue and the index with an empty
    /// library. A failure leaves both as they were.
    @Test("a library that cannot be read fails the sweep rather than reading as empty")
    func anUnreadableLibraryIsAFailure() async throws {
        try insertHike(title: "Thumsee Loop")
        let reads = LibraryTotalsSweep.Reads(
            hikes: { _ in throw ReadFailure() },
            walks: LibraryTotalsSweep.Reads.store.walks
        )

        await #expect(throws: HikeIntentFailure.storage) {
            try await self.coordinator(reading: reads).finishedHikes()
        }
    }

    // MARK: - Harness

    private func coordinator(reading reads: LibraryTotalsSweep.Reads = .store) -> HikeIntentCoordinator {
        let instance = HikeRecorder(
            container: container,
            source: StubRecordingLocationSource(),
            defaults: Scratch.defaults(),
            powerMonitor: PowerStateMonitor(
                read: { PowerState() },
                observesNotifications: false
            ),
            journalDirectory: nil,
            automaticallyRecovers: false
        )
        recorder = instance
        return HikeIntentCoordinator(
            recorder: instance,
            container: container,
            clock: { [now] in now },
            libraryReads: reads
        )
    }

    /// Saved, because the coordinator reads through a fresh `ModelContext`.
    private func insertHike(
        title: String,
        daysAgo: Double = 0,
        clockSeconds: TimeInterval? = 3600,
        configure: (Hike) -> Void = { _ in /* no-op */ }
    ) throws {
        let start = now.addingTimeInterval(-daysAgo * 24 * 3600)
        let route = [
            RouteCoordinate(latitude: 47.63, longitude: 12.86, timestamp: clockSeconds.map { _ in start }),
            RouteCoordinate(latitude: 47.64, longitude: 12.86),
            RouteCoordinate(
                latitude: 47.65,
                longitude: 12.86,
                timestamp: clockSeconds.map { start.addingTimeInterval($0) }
            ),
            RouteCoordinate(latitude: 47.66, longitude: 12.86),
        ]
        let hike = Hike(title: title, distanceMeters: 1000, date: start, route: route)
        context.insert(hike)
        configure(hike)
        try context.save()
    }
}
