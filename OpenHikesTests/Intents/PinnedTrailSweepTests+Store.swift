//
//  PinnedTrailSweepTests+Store.swift
//  OpenHikesTests
//
//  The same sweep end to end, from a pinned hike's read to the files a
//  widget draws: the real read of an in-memory store, the live feed's own
//  writer and the App Group's snapshot files, under `SharedStore`'s
//  task-local temporary root. Only the map lane is a log, because a pinned
//  trail's map is a MapKit render and its prune belongs to the renderer
//  singleton.
//
//  A hike deleted on another device is a row this store never held: made in
//  a container of its own, with its old snapshot left on disk as an earlier
//  launch would have left it (#1378).
//

import Foundation
@testable import OpenHikes
import OpenHikesData
@testable import OpenHikesShared
import SwiftData
import Synchronization
import Testing

extension PinnedTrailSweepTests {
    /// What a store that cannot answer throws.
    nonisolated struct StoreRefusal: Error {}

    @Test("a pinned hike deleted elsewhere loses its snapshot, and one still here keeps its own")
    func aHikeDeletedElsewhereLosesItsSnapshot() async throws {
        let here = try Fixture.modelContainer()
        let present = try Self.savedHike(in: here, title: "Still here")
        let deleted = try Self.hikeElsewhere(title: "Deleted on another device")
        let log = WriteLog()
        try await withStore {
            SharedStore.saveTrailSnapshot(try await Self.snapshot(of: present))
            SharedStore.saveTrailSnapshot(try await Self.snapshot(of: deleted))

            await SharedHikeCatalogPublisher.publishPinnedTrails(
                Self.storeSweep(
                    pinning: [present.hikeID, deleted.hikeID],
                    in: here,
                    writer: Self.writer(log),
                    into: log
                )
            )

            #expect(SharedStore.loadTrailSnapshot(for: deleted.hikeID) == nil)
            #expect(SharedStore.loadTrailSnapshot(for: present.hikeID)?.title == "Still here")
            #expect(
                log.recorded == Writes(published: [present.hikeID], keptBasemaps: [[present.hikeID]], reloads: 1)
            )
        }
    }

    /// The other half of the distinction: a store that could not answer is
    /// not a deletion, and the widget keeps drawing the trail it had.
    @Test("a pinned hike whose read failed keeps its snapshot and map, and nothing redraws")
    func aFailedReadKeepsTheSnapshot() async throws {
        let here = try Fixture.modelContainer()
        let hike = try Self.savedHike(in: here, title: "Unreadable for now")
        let log = WriteLog()
        try await withStore {
            let old = try await Self.snapshot(of: hike)
            SharedStore.saveTrailSnapshot(old)

            await SharedHikeCatalogPublisher.publishPinnedTrails(
                Self.storeSweep(
                    pinning: [hike.hikeID],
                    in: here,
                    writer: Self.writer(log),
                    fetch: { _, _ in throw StoreRefusal() },
                    into: log
                )
            )

            #expect(SharedStore.loadTrailSnapshot(for: hike.hikeID) == old)
            #expect(log.recorded == Writes(keptBasemaps: [[hike.hikeID]]))
        }
    }

    /// A launch whose store would not open runs on an empty in-memory one,
    /// which finds every pin gone without failing. That is no answer about
    /// the store the pins were made from, and a map deleted on it comes back
    /// only with a render, on a launch that has the network.
    @Test("a launch on the in-memory fallback keeps every pinned trail's snapshot and map")
    func theFallbackStoreKeepsEveryPin() async throws {
        let fallback = try Fixture.modelContainer()
        let pinned = try Self.hikeElsewhere(title: "In the store that would not open")
        let log = WriteLog()
        try await withStore {
            let old = try await Self.snapshot(of: pinned)
            SharedStore.saveTrailSnapshot(old)

            await SharedHikeCatalogPublisher.publishPinnedTrails(
                Self.storeSweep(
                    pinning: [pinned.hikeID],
                    in: fallback,
                    writer: Self.writer(log),
                    into: log,
                    storageIsDurable: false
                )
            )

            #expect(SharedStore.loadTrailSnapshot(for: pinned.hikeID) == old)
            #expect(log.recorded == Writes(keptBasemaps: [[pinned.hikeID]]))
        }
    }

    /// The live feed's trail is the feed's, as #1160 made its static route:
    /// its next write would put the mirror back, so a prune in between only
    /// blanks the pinned widget for the length of a fix.
    @Test("a hike that is gone keeps its snapshot while the live feed holds it")
    func theLiveFeedKeepsItsOwnTrail() async throws {
        let here = try Fixture.modelContainer()
        let deleted = try Self.hikeElsewhere(title: "Followed, then deleted elsewhere")
        let log = WriteLog()
        try await withStore {
            let writer = Self.writer(log)
            let live = try await Self.snapshot(of: deleted)
            #expect(await writer.save(live, ifCurrent: 0))

            await SharedHikeCatalogPublisher.publishPinnedTrails(
                Self.storeSweep(pinning: [deleted.hikeID], in: here, writer: writer, into: log)
            )

            #expect(SharedStore.loadTrailSnapshot(for: deleted.hikeID) == live)
            #expect(SharedStore.load() == live)
            #expect(log.recorded == Writes(keptBasemaps: [[deleted.hikeID]]))
        }
    }

    /// The takeover rule survives: the files still go, since nothing should
    /// draw them, but the redraw is the trail feed's and a recording owns
    /// the widget. Its own end redraws unconditionally, and finds them gone.
    @Test("while a recording owns the widget, a gone pin's snapshot goes without a redraw")
    func aRecordingKeepsTheWidget() async throws {
        let here = try Fixture.modelContainer()
        let deleted = try Self.hikeElsewhere(title: "Deleted while recording")
        let log = WriteLog()
        try await withStore {
            let recording = Self.recording(along: deleted)
            try SharedStore.saveRecording(recording)
            SharedStore.saveTrailSnapshot(try await Self.snapshot(of: deleted))

            await SharedHikeCatalogPublisher.publishPinnedTrails(
                Self.storeSweep(pinning: [deleted.hikeID], in: here, writer: Self.writer(log), into: log)
            )

            #expect(SharedStore.loadTrailSnapshot(for: deleted.hikeID) == nil)
            #expect(SharedStore.loadRecording()?.sessionID == recording.sessionID)
            #expect(log.recorded == Writes(keptBasemaps: [[]]))
        }
    }

    /// A launch and two returns to the front, one after another as the app
    /// queues them.
    @Test("sweeps asked for together write a new pin once, and redraw once")
    func sweepsTogetherWriteOnce() async throws {
        let here = try Fixture.modelContainer()
        let hike = try Self.savedHike(in: here, title: "Just pinned")
        let log = WriteLog()
        try await withStore {
            let sweep = Self.storeSweep(pinning: [hike.hikeID], in: here, writer: Self.writer(log), into: log)
            let queue = SerialAsyncQueue()
            queue.enqueue { await SharedHikeCatalogPublisher.publishPinnedTrails(sweep) }
            queue.enqueue { await SharedHikeCatalogPublisher.publishNewPins(sweep) }
            queue.enqueue { await SharedHikeCatalogPublisher.publishNewPins(sweep) }
            await queue.drain()

            #expect(SharedStore.loadTrailSnapshot(for: hike.hikeID)?.title == "Just pinned")
            #expect(log.recorded == Writes(published: [hike.hikeID], keptBasemaps: [[hike.hikeID]], reloads: 1))
        }
    }

    @Test("while a recording owns the widget, a new pin is filed without a redraw")
    func aRecordingHoldsBackTheRedraw() async throws {
        let here = try Fixture.modelContainer()
        let hike = try Self.savedHike(in: here, title: "Pinned while recording")
        let log = WriteLog()
        try await withStore {
            try SharedStore.saveRecording(Self.recording(along: hike))

            await SharedHikeCatalogPublisher.publishNewPins(
                Self.storeSweep(pinning: [hike.hikeID], in: here, writer: Self.writer(log), into: log)
            )

            #expect(SharedStore.loadTrailSnapshot(for: hike.hikeID)?.title == "Pinned while recording")
            #expect(log.recorded == Writes(published: [hike.hikeID]))
        }
    }

    /// The launch's prune takes the mirror of a walked trail that is neither
    /// pinned nor selected, and the walk's next write can be a long pause away.
    @Test("pinning the trail the live feed holds files the feed's own copy", arguments: [false, true])
    func theLiveFeedsMirrorIsPutBack(atLaunch: Bool) async throws {
        let here = try Fixture.modelContainer()
        let hike = try Self.savedHike(in: here, title: "Walked, then pinned")
        let log = WriteLog()
        try await withStore {
            let writer = Self.writer(log)
            var live = try await Self.snapshot(of: hike)
            live.walk = SharedTrailSnapshot.Walk(
                state: .paused,
                coveredFraction: 0.5,
                furthestDistanceMeters: 500,
                activeSeconds: 300,
                startedAt: Date(timeIntervalSince1970: 1_750_000_000)
            )
            #expect(await writer.save(live, ifCurrent: 0))
            SharedStore.pruneTrailSnapshots(keeping: [])

            let sweep = Self.storeSweep(pinning: [hike.hikeID], in: here, writer: writer, into: log)
            if atLaunch {
                await SharedHikeCatalogPublisher.publishPinnedTrails(sweep)
            } else {
                await SharedHikeCatalogPublisher.publishNewPins(sweep)
            }

            #expect(SharedStore.loadTrailSnapshot(for: hike.hikeID) == live)
            #expect(log.recorded.reloads == 1)
        }
    }

    /// The deletion has cleared the hike's files by the time the sweep writes
    /// one, and no later return to the front would look at it again.
    @Test("a hike deleted while its snapshot is built does not get one", arguments: [false, true])
    func aDeletionDuringTheBuildWins(atLaunch: Bool) async throws {
        let here = try Fixture.modelContainer()
        let hike = try Self.savedHike(in: here, title: "Deleted while it was read")
        let log = WriteLog()
        try await withStore {
            let sweep = Self.storeSweep(
                pinning: [hike.hikeID],
                in: here,
                writer: Self.writer(log),
                into: log,
                afterBuild: { await Self.delete(hike.hikeID, from: here) }
            )
            if atLaunch {
                await SharedHikeCatalogPublisher.publishPinnedTrails(sweep)
            } else {
                await SharedHikeCatalogPublisher.publishNewPins(sweep)
            }

            #expect(SharedStore.loadTrailSnapshot(for: hike.hikeID) == nil)
            #expect(log.recorded == (atLaunch ? Writes(keptBasemaps: [[]], reloads: 1) : Writes()))
        }
    }

    /// A map's turn can come long after its trail was filed, and its render takes
    /// as long as the network does.
    @Test("a map is drawn of the route as it is filed by then, and again for one edited meanwhile")
    func aMapFollowsTheFiledRoute() async throws {
        let input = try Self.hikeElsewhere(title: "Edited while its map was drawn")
        let filed = try await Self.snapshot(of: input)
        var shorter = filed
        shorter.polyline = Array(filed.polyline.dropLast())
        let edited = shorter
        let rendered = Mutex<[[SharedTrailSnapshot.CodableCoordinate]]>([])
        try await withStore {
            let render: @Sendable (UUID, [SharedTrailSnapshot.CodableCoordinate]) async -> Void = { _, polyline in
                rendered.withLock { $0.append(polyline) }
                SharedStore.saveTrailSnapshot(edited)
            }
            await SharedHikeCatalogPublisher.refreshFiledMap(of: input.hikeID, render: render)
            #expect(rendered.withLock { $0.isEmpty }, "a trail with no snapshot has no use for a map")

            SharedStore.saveTrailSnapshot(filed)
            await SharedHikeCatalogPublisher.refreshFiledMap(of: input.hikeID, render: render)
            #expect(rendered.withLock { $0 } == [filed.polyline, edited.polyline])
        }
    }

    /// As the app deletes one, its shared files included.
    private static func delete(_ hikeID: UUID, from container: ModelContainer) {
        do {
            let context = ModelContext(container)
            let hike = try #require(try SharedHikeCatalogPublisher.fetchHike(context, hikeID))
            let tiles = TileSandbox()
            let outcome = HikeDeletion.delete(
                hike,
                among: [hike],
                autoSave: AutoSaveController(store: tiles.store, drainInterval: nil),
                storageIsDurable: true,
                store: HikePhotoStore(storageRoot: Scratch.path())
            )
            guard case .committed = outcome else { throw StoreRefusal() }
        } catch {
            Issue.record(error)
        }
    }

    /// The live sweep's own parts, but for the map lane, which logs; and the
    /// live feed's writer, whose redraws the log counts.
    private static func storeSweep(
        pinning pinned: Set<UUID>,
        in container: ModelContainer,
        writer: BackgroundTrailTracker.SnapshotWriter,
        fetch: @escaping @Sendable (ModelContext, UUID) throws -> Hike? = SharedHikeCatalogPublisher.fetchHike,
        into log: WriteLog,
        storageIsDurable: Bool = true,
        afterBuild: @escaping @Sendable () async -> Void = { /* Most stores stand still. */ }
    ) -> SharedHikeCatalogPublisher.PinnedTrailSweep {
        let publication = SharedHikeCatalogPublisher.PinnedTrailPublication(
            build: { hikeID in
                let build = await SharedHikeCatalogPublisher.PinnedTrailPublication.liveBuild(
                    of: hikeID,
                    in: container,
                    storageIsDurable: storageIsDurable,
                    fetch: fetch
                )
                await afterBuild()
                return build
            },
            isGone: { await SharedHikeCatalogPublisher.isGone($0, from: container) },
            refreshBasemap: { hikeID in log.record { $0.published.append(hikeID) } }
        )
        return SharedHikeCatalogPublisher.PinnedTrailSweep(
            pinnedTrails: { .known(pinned) },
            selectedHikeIDs: { [] },
            hasTrailSnapshot: { SharedStore.hasTrailSnapshot(for: $0) },
            publishTrail: { hikeID in
                await SharedHikeCatalogPublisher.publishTrail(hikeID, writer: writer, publication: publication)
            },
            pruneTrailSnapshots: { SharedStore.pruneTrailSnapshots(keeping: $0) },
            pruneBasemaps: { kept in log.record { $0.keptBasemaps.append(kept) } },
            reloadWidgets: { await writer.reloadWidget() }
        )
    }

    private static func writer(_ log: WriteLog) -> BackgroundTrailTracker.SnapshotWriter {
        BackgroundTrailTracker.SnapshotWriter(
            generation: BackgroundTrailTracker.SelectionGeneration(),
            widgetReload: TrailWidgetReload(reload: { log.record { $0.reloads += 1 } })
        )
    }

    /// A hike in `container`, saved so the sweep's own context can read it.
    private static func savedHike(in container: ModelContainer, title: String) throws -> HikeRouteInput {
        let context = ModelContext(container)
        let hike = Fixture.hike(in: context, title: title)
        try context.save()
        return HikeRouteInput(hike: hike)
    }

    /// A hike this device's store has never held: what a row deleted on
    /// another device leaves of itself here.
    private static func hikeElsewhere(title: String) throws -> HikeRouteInput {
        HikeRouteInput(hike: Fixture.hike(in: try Fixture.modelContext(), title: title))
    }

    private static func snapshot(of input: HikeRouteInput) async throws -> SharedTrailSnapshot {
        try #require(await BackgroundTrailTracker.buildSnapshotOffMain(from: input, liveFix: nil))
    }

    /// A recording in progress, which owns the widget whatever is pinned.
    private static func recording(along input: HikeRouteInput) -> SharedRecordingSnapshot {
        SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: .now,
            distanceMeters: input.totalDistanceMeters,
            pointCount: input.route.count,
            polyline: input.route.map { .init(latitude: $0.latitude, longitude: $0.longitude) },
            isCapturingFixes: true
        )
    }

    private func withStore(_ body: () async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pinned-sweep-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await SharedStore.$containerOverride.withValue(SharedStore.ContainerOverride { root }, operation: body)
    }
}
