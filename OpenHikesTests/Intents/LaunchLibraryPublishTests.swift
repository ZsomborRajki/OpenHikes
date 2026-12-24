//
//  LaunchLibraryPublishTests.swift
//  OpenHikesTests
//
//  The launch reads the library once and hands the one list to the App
//  Group's catalogue and to Spotlight. Each read fetches every hike into a
//  context of its own, and the two consumers used to make that read for
//  themselves from two detached tasks at once, so a launch held the library
//  twice, in two readings free to disagree (#1025).
//
//  Counted through the coordinator's read seam, `LibraryTotalsSweep.Reads`,
//  and asserted on what each consumer was handed. The consumers are injected
//  because the app's are the App Group, the watch link and the system's
//  Spotlight index, none of which a suite may touch.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing

@Suite("Launch library publish")
final class LaunchLibraryPublishTests {
    private struct ReadFailure: Error {}

    /// How many times the library was fetched, and what each consumer got.
    nonisolated final class Log: Sendable {
        nonisolated struct Entries: Sendable {
            var reads = 0
            /// When each read began, by the wall clock, which the catalogue
            /// must not be stamped after.
            var readStarts: [Date] = []
            var catalogs: [[FinishedHikeReport]] = []
            var catalogStamps: [Date] = []
            var spotlights: [[FinishedHikeReport]] = []
        }

        private let entries = Mutex(Entries())

        var recorded: Entries { entries.withLock { $0 } }

        func record(_ change: @Sendable (inout Entries) -> Void) {
            entries.withLock { change(&$0) }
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

    @Test("the library is read once, and both consumers are handed that one list")
    func oneReadFeedsEveryConsumer() async throws {
        try insertHike(title: "Older", daysAgo: 2)
        try insertHike(title: "Newer", daysAgo: 1)
        let log = Log()

        await SharedHikeCatalogPublisher.publishLibrary(
            from: coordinator(reading: countingReads(into: log)),
            to: consumers(into: log)
        )

        let recorded = log.recorded
        #expect(recorded.reads == 1)
        #expect(recorded.catalogs.map { $0.map(\.title) } == [["Newer", "Older"]])
        #expect(recorded.spotlights == recorded.catalogs)
    }

    /// A hike sent to the watch while the read ran may be missing from the
    /// catalogue, which then must not read as a catalogue made after the
    /// send, or the watch is told the hike is gone — see
    /// `WatchSentHikes.rows(in:)`.
    @Test("the catalogue is stamped as the read begins, not as it ends")
    func catalogIsStampedAtTheReadsStart() async throws {
        try insertHike(title: "Thumsee Loop")
        let log = Log()

        await SharedHikeCatalogPublisher.publishLibrary(
            from: coordinator(reading: countingReads(into: log)),
            to: consumers(into: log)
        )

        let recorded = log.recorded
        let stamp = try #require(recorded.catalogStamps.first)
        let fetched = try #require(recorded.readStarts.first)
        #expect(stamp <= fetched)
    }

    /// An empty list would replace the catalogue and the index with an empty
    /// library; a failed read must leave both as they were.
    @Test("a library that cannot be read reaches neither the catalogue nor Spotlight")
    func aFailedReadReachesNoConsumer() async throws {
        try insertHike(title: "Thumsee Loop")
        let log = Log()
        let failing = LibraryTotalsSweep.Reads(
            hikes: { _ in
                log.record { $0.reads += 1 }
                throw ReadFailure()
            },
            walks: LibraryTotalsSweep.Reads.store.walks
        )

        await SharedHikeCatalogPublisher.publishLibrary(
            from: coordinator(reading: failing),
            to: consumers(into: log)
        )

        let recorded = log.recorded
        #expect(recorded.reads == 1)
        #expect(recorded.catalogs.isEmpty)
        #expect(recorded.spotlights.isEmpty)
    }

    /// The in-memory fallback's store reads without an error and holds no hike.
    @Test("a launch on the in-memory store hands no consumer its empty library")
    func anInMemoryLaunchReachesNoConsumer() async {
        let log = Log()
        let inMemory = coordinator(reading: countingReads(into: log), storageIsDurable: false)

        await SharedHikeCatalogPublisher.publishLibrary(from: inMemory, to: consumers(into: log))

        #expect(log.recorded.catalogs.isEmpty)
        #expect(log.recorded.spotlights.isEmpty)
    }

    /// The launch prunes by the pins it read as it began. A trail filed beside it
    /// for a pin made since would lose its file again.
    @Test("a return to the front waits until the launch's sweep is done", .timeLimit(.minutes(1)))
    func aReturnToTheFrontWaitsForTheLaunch() async {
        let earlier = UUID()
        let since = UUID()
        let writes = PinnedTrailSweepTests.WriteLog()
        let launch = TestGate()
        let finished = TestGate()

        SharedHikeCatalogPublisher.queueLaunch(
            from: coordinator(reading: LibraryTotalsSweep.Reads.store),
            to: consumers(into: Log()),
            sweeping: PinnedTrailSweepTests.sweep(
                answering: .known([earlier]),
                selected: [],
                into: writes,
                missing: [earlier],
                whenAsked: { await launch.wait() }
            )
        )
        SharedHikeCatalogPublisher.queueNewPins(
            PinnedTrailSweepTests.sweep(
                answering: .known([earlier, since]),
                selected: [],
                into: writes,
                missing: [earlier, since]
            )
        )
        SharedHikeCatalogPublisher.queueNewPins(
            PinnedTrailSweepTests.sweep(
                answering: .unknown,
                selected: [],
                into: writes,
                whenAsked: { finished.open() }
            )
        )
        // A sweep that did not wait has run by the time a queue like theirs has.
        let beside = SerialAsyncQueue(priority: .utility)
        await beside.drain()
        launch.open()
        await finished.wait()

        #expect(
            writes.recorded == PinnedTrailSweepTests.Writes(
                published: [earlier, since],
                keptSnapshots: [[earlier]],
                keptBasemaps: [[earlier]],
                reloads: 2
            )
        )
    }

    // MARK: - Harness

    private func countingReads(into log: Log) -> LibraryTotalsSweep.Reads {
        LibraryTotalsSweep.Reads(
            hikes: { context in
                log.record { entries in
                    entries.reads += 1
                    entries.readStarts.append(.now)
                }
                return try LibraryTotalsSweep.Reads.store.hikes(context)
            },
            walks: LibraryTotalsSweep.Reads.store.walks
        )
    }

    private func consumers(into log: Log) -> SharedHikeCatalogPublisher.LibraryConsumers {
        SharedHikeCatalogPublisher.LibraryConsumers(
            catalog: { reports, readAt in
                log.record { entries in
                    entries.catalogs.append(reports)
                    entries.catalogStamps.append(readAt)
                }
            },
            spotlight: { reports in log.record { $0.spotlights.append(reports) } }
        )
    }

    private func coordinator(
        reading reads: LibraryTotalsSweep.Reads,
        storageIsDurable: Bool = true
    ) -> HikeIntentCoordinator {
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
            libraryReads: reads,
            storageIsDurable: storageIsDurable
        )
    }

    /// Saved rather than inserted, because the coordinator answers through a
    /// fresh `ModelContext`.
    private func insertHike(title: String, daysAgo: Double = 0) throws {
        let start = now.addingTimeInterval(-daysAgo * 24 * 3600)
        let route = [
            RouteCoordinate(latitude: 47.63, longitude: 12.86, timestamp: start),
            RouteCoordinate(latitude: 47.64, longitude: 12.86, timestamp: start.addingTimeInterval(1800)),
        ]
        context.insert(Hike(title: title, distanceMeters: 1000, date: start, route: route))
        try context.save()
    }
}
