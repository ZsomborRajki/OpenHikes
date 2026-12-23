//
//  SelectedLineTests.swift
//  OpenHikesTests
//
//  The selected hike's line is read once, in a context of its own off the main
//  actor, and handed to the map's projection, its colors, auto-save's corridor
//  and the widget's snapshot.
//
//  The tests give the store a line the main context's hike is never told of,
//  through a sibling context, and leave that hike a single point. So a reader
//  that still read it there would draw, color, save and publish nothing.
//
//  One of the widget feeds because selecting a hike publishes to the App Group
//  file they share.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import SwiftData
import Synchronization
import Testing

extension WidgetFeedSuites {
@Suite("Selected line", .serialized)
final class SelectedLineTests {
    /// Which threads the store's fetch ran on, one entry per call. Given a
    /// stand-in, it answers with that row instead of the one asked for.
    nonisolated final class FetchLog: Sendable {
        private let threads = Mutex<[Bool]>([])
        private let standIn: PersistentIdentifier?

        init(answeringWith standIn: PersistentIdentifier? = nil) {
            self.standIn = standIn
        }

        var ranOnMainThread: [Bool] { threads.withLock { $0 } }

        func fetch(_ context: ModelContext, _ id: PersistentIdentifier) throws -> Hike? {
            threads.withLock { $0.append(Thread.isMainThread) }
            return try SelectedLine.fetchHike(context, standIn ?? id)
        }
    }

    struct Readers {
        let cache: DisplayedRouteCoordinateCache
        let shading: RouteShading
        let autoSave: AutoSaveController
        let tracker: BackgroundTrailTracker
    }

    let container: ModelContainer
    let context: ModelContext
    private let defaults: UserDefaults
    private let sandbox = TileSandbox()
    private let reloads = WidgetReloadSpy()

    init() throws {
        container = try Fixture.modelContainer()
        context = ModelContext(container)
        defaults = Scratch.defaults()
        SharedStore.clear()
    }

    deinit {
        SharedStore.clear()
    }

    /// The ridge moved half a degree north, some 55 km, well clear of the
    /// original's 1.5 km auto-save corridor. It keeps its heights, so it is
    /// colored by steepness too.
    static let movedRoute = Fixture.ridgeRoute.map { point in
        var moved = point
        moved.latitude += 0.5
        return moved
    }

    private static let movedLength = RouteProfile(route: movedRoute).totalDistanceMeters

    static func isOnMovedRoute(_ coordinate: CLLocationCoordinate2D?) -> Bool {
        (coordinate?.latitude ?? 0) > (Fixture.ridgeRoute.last?.latitude ?? 0) + 0.4
    }

    static func start(of snapshot: SharedTrailSnapshot?) -> CLLocationCoordinate2D? {
        snapshot?.polyline.first.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
    }

    func readers(
        reading lines: SelectedLine,
        monitor: StubLocationMonitor = StubLocationMonitor(),
        regionMonitor: FakeTrailRegionMonitor? = nil
    ) -> Readers {
        Readers(
            cache: DisplayedRouteCoordinateCache(),
            shading: RouteShading(provider: nil, defaults: defaults, lines: lines),
            autoSave: AutoSaveController(store: sandbox.store, drainInterval: nil, lines: lines),
            tracker: BackgroundTrailTracker(
                container: container,
                monitor: monitor,
                regionMonitor: regionMonitor,
                defaults: defaults,
                widgetReload: reloads.reload,
                lines: lines
            )
        )
    }

    /// What `OpenHikesView`'s selection handler does with a finished hike, in
    /// its order, and then everything that has to land.
    func select(_ hike: Hike, into readers: Readers, from lines: SelectedLine) async {
        readers.cache.prepare(for: hike, from: lines)
        readers.shading.follow(hike)
        readers.autoSave.hikeSelectionChanged(to: hike)
        readers.tracker.hikeSelectionChanged(to: hike)
        await readers.cache.preparation?.value
        await readers.shading.measurement?.value
        await readers.autoSave.waitForActivation()
        await readers.tracker.waitForSelectionPublish()
    }

    /// Whether auto-save claims a tile drawn on `point` for `hike`.
    func claims(_ point: RouteCoordinate, for hike: Hike, key: String) async throws -> Bool {
        let z = 17
        let x = SlippyTileMath.tileX(point.longitude, z: z)
        let y = SlippyTileMath.tileY(point.latitude, z: z)
        try sandbox.browse(key: key)
        await offMain { sandbox.store.considerPersisting(key: key, z: z, x: x, y: y) }
        return sandbox.store.drainPendingKeys(for: hike.id).contains(key)
    }

    /// A saved hike of one point, decoded in the main context, whose line and
    /// length a sibling context has replaced in the store.
    private func hikeWhoseStoreMovedOn() throws -> Hike {
        let hike = Fixture.hike(in: context, route: Array(Fixture.ridgeRoute.prefix(1)))
        try context.save()
        #expect(hike.route.count == 1)
        let sibling = ModelContext(container)
        let id = hike.id
        let stored = try Fixture.hike(id, in: sibling)
        stored.replaceRoute(with: Self.movedRoute)
        stored.distanceMeters = Self.movedLength
        try sibling.save()
        return hike
    }

    @Test("every reader of a selection is handed the line the store holds")
    func everyReaderIsHandedTheStoredLine() async throws {
        let hike = try hikeWhoseStoreMovedOn()
        try #require(
            hike.route.count == 1 && !hike.hasChanges,
            "the premise: the main context's hike was never told of the sibling's save"
        )
        let lines = SelectedLine()
        let readers = readers(reading: lines)

        await select(hike, into: readers, from: lines)

        #expect(Self.isOnMovedRoute(readers.cache.drawnRoute(for: hike)?.coordinates.first), "the drawn line")
        #expect(!readers.shading.stretches.isEmpty)
        #expect(
            readers.shading.stretches.allSatisfy { Self.isOnMovedRoute($0.coordinates.first) },
            "the colours"
        )
        let onMoved = try await claims(Self.movedRoute[2], for: hike, key: "selected-line/17/moved@2.0")
        let onOriginal = try await claims(Fixture.ridgeRoute[2], for: hike, key: "selected-line/17/original@2.0")
        #expect(onMoved && !onOriginal, "the corridor")
        #expect(Self.isOnMovedRoute(Self.start(of: SharedStore.load())), "the widget")
    }

    /// The length the main context still holds belongs to another save, and
    /// the distance left and the progress would be read against it.
    @Test("the widget measures the line it draws by the length saved with it")
    func theWidgetMeasuresTheStoredLine() async throws {
        let hike = try hikeWhoseStoreMovedOn()
        try #require(
            !hike.distanceMeters.isApproximatelyEqual(to: Self.movedLength, absoluteTolerance: 1),
            "the premise: the main context's copy still holds another save's length"
        )
        let lines = SelectedLine()

        await select(hike, into: readers(reading: lines), from: lines)

        let snapshot = try #require(SharedStore.load())
        #expect(Self.isOnMovedRoute(Self.start(of: snapshot)))
        #expect(snapshot.totalDistanceMeters.isApproximatelyEqual(to: Self.movedLength, absoluteTolerance: 0.001))
    }

    /// A selection's read is not cancelled with its publication. One that
    /// lands late still ends that publication, a line of one point being
    /// nothing to draw, and that must not take down the region the newer
    /// selection registered.
    @Test("a read that lands after the next selection leaves that one's region alone")
    func aLateReadKeepsTheNewerRegion() async throws {
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        defaults.set(true, forKey: SettingsKey.trailRegionCleared)
        let monitor = StubLocationMonitor()
        monitor.authorization = .always
        let regionMonitor = FakeTrailRegionMonitor()
        let held = HeldLineFetch(holding: 1)
        defer { held.open() }
        let lines = SelectedLine(fetch: held.fetch)
        let tracker = readers(reading: lines, monitor: monitor, regionMonitor: regionMonitor).tracker
        let point = Fixture.hike(in: context, title: "One Point", route: Array(Fixture.ridgeRoute.prefix(1)))
        let ridge = Fixture.hike(in: context, title: "Ridge")
        try context.save()

        tracker.hikeSelectionChanged(to: point)
        // Let run until it waits, while the held read's publication is still
        // the latest. The next selection replaces that publication without
        // stopping it, and this outlasts both.
        let leftBehind = Task { await tracker.waitForSelectionPublish() }
        await settleDelegateHop()
        tracker.hikeSelectionChanged(to: ridge)
        await tracker.waitForSelectionPublish()
        try #require(await regionMonitor.registeredRegion != nil, "the premise: the newer selection's region")

        held.open()
        await leftBehind.value
        #expect(await regionMonitor.registeredRegion != nil)
    }

    /// The caller is the main actor, so a read on its caller's executor fails.
    /// The fetch answers with another row's line, so a reader that read a copy
    /// of its own draws the hike's line and fails.
    @Test("one read, off the main thread, serves all four readers")
    func oneReadServesEveryReader() async throws {
        #expect(pthread_main_np() != 0, "the bug needs a main-actor caller to reproduce")
        let hike = Fixture.hike(in: context)
        let marker = Fixture.hike(in: context, title: "Marker", route: Self.movedRoute)
        try context.save()
        let log = FetchLog(answeringWith: marker.persistentModelID)
        let lines = SelectedLine(fetch: log.fetch)
        let readers = readers(reading: lines)

        await select(hike, into: readers, from: lines)

        #expect(log.ranOnMainThread == [false])
        #expect(Self.isOnMovedRoute(readers.cache.drawnRoute(for: hike)?.coordinates.first), "the drawn line")
        #expect(readers.shading.hikeID == hike.id && !readers.shading.stretches.isEmpty)
        #expect(readers.shading.stretches.allSatisfy { Self.isOnMovedRoute($0.coordinates.first) }, "the colours")
        #expect(try await claims(Self.movedRoute[2], for: hike, key: "selected-line/17/shared@2.0"), "the corridor")
        #expect(Self.isOnMovedRoute(Self.start(of: SharedStore.load())), "the widget")

        // Asked again with nothing written: another *Color By*, another map.
        readers.shading.setColoring(.difficulty)
        readers.shading.setColoring(.elevation)
        await readers.shading.measurement?.value
        readers.autoSave.hikeSelectionChanged(to: hike)
        await readers.autoSave.waitForActivation()
        #expect(log.ranOnMainThread == [false], "the same line is not read twice")
    }

    /// Another context sees only what was saved, so a hike with unsaved edits
    /// is read from the hike in hand.
    @Test("a hike with edits its store has not had is read where it is")
    func anUnsavedLineIsReadInPlace() async throws {
        let log = FetchLog()
        let lines = SelectedLine(fetch: log.fetch)
        let neverSaved = Fixture.hike(in: context, title: "Never Saved", route: Self.movedRoute)
        #expect(await lines.read(of: neverSaved).route == Self.movedRoute)

        let edited = Fixture.hike(in: context, title: "Edited")
        try context.save()
        edited.replaceRoute(with: Self.movedRoute)
        #expect(edited.hasChanges)
        #expect(await lines.read(of: edited).route == Self.movedRoute, "the edit, not the store's line before it")
        #expect(log.ranOnMainThread.isEmpty)
    }

    /// Heights filled onto a line are written and saved with no change of
    /// selection to announce them, so each of the four follows the line on its
    /// own, through the watch ``SelectedLine`` arms for it.
    @Test("a line written to the selected hike reaches all four readers from one new read")
    func aWrittenLineReachesEveryReader() async throws {
        let hike = Fixture.hike(in: context)
        try context.save()
        let log = FetchLog()
        let lines = SelectedLine(fetch: log.fetch)
        let readers = readers(reading: lines)
        await select(hike, into: readers, from: lines)
        let drawn = try #require(readers.cache.drawnRoute(for: hike))

        hike.replaceRoute(with: Self.movedRoute)
        try context.save()
        await settleDelegateHop(until: "the new line is drawn, coloured and on the widget") {
            Self.isOnMovedRoute(readers.cache.drawnRoute(for: hike)?.coordinates.first)
                && readers.shading.stretches.contains { Self.isOnMovedRoute($0.coordinates.first) }
                && Self.isOnMovedRoute(Self.start(of: SharedStore.load()))
        }
        await readers.tracker.waitForSelectionPublish()
        await readers.autoSave.waitForActivation()

        #expect(readers.cache.drawnRoute(for: hike)?.revision != drawn.revision)
        #expect(log.ranOnMainThread == [false, false], "the new line is read once, off the main thread")
        let onMoved = try await claims(Self.movedRoute[2], for: hike, key: "selected-line/17/edited@2.0")
        let onOriginal = try await claims(Fixture.ridgeRoute[2], for: hike, key: "selected-line/17/before@2.0")
        #expect(onMoved && !onOriginal, "the corridor follows the new line")
    }

    /// While the hikes list is up, every save of any hike tells every hike's
    /// line watch that its line was written. The widget and auto-save compare
    /// before they rebuild. Waited out through that comparison and any
    /// publication it started.
    @Test("a line written again unchanged spends no widget reload and keeps the corridor")
    func anUnchangedLineCostsNothing() async throws {
        let hike = Fixture.hike(in: context)
        try context.save()
        let lines = SelectedLine()
        let readers = readers(reading: lines)
        await select(hike, into: readers, from: lines)
        let published = reloads.count
        let watched = try #require(readers.tracker.followedLine?.write)

        hike.replaceRoute(with: hike.route)
        try context.save()
        let kept = try await claims(Fixture.ridgeRoute[2], for: hike, key: "selected-line/17/unchanged@2.0")
        await settleDelegateHop(until: "the widget's watch hears the write") {
            readers.tracker.followedLine?.write !== watched
        }
        await readers.tracker.followedLine?.check?.value
        await readers.tracker.waitForSelectionPublish()

        #expect(kept, "the corridor stayed up for the same line")
        #expect(reloads.count == published, "the same line is not published again")
        #expect(readers.tracker.followedLine?.read === lines.read(of: hike), "not a second copy of the same line")
    }

    /// A line another context saved need not be told to this one, so the
    /// readers keep theirs until ``SelectedLine/refresh()`` asks. With nothing
    /// new in the store it changes nothing, which is waited out by a write
    /// whose landing must be the only new projection.
    @Test("a refresh hands a line another context saved to all four readers")
    func aRefreshDeliversAStoredLine() async throws {
        let hike = Fixture.hike(in: context)
        try context.save()
        let lines = SelectedLine()
        let readers = readers(reading: lines)
        await select(hike, into: readers, from: lines)
        let first = try #require(readers.cache.drawnRoute(for: hike))

        lines.refresh()
        await lines.refreshing?.value
        hike.replaceRoute(with: Fixture.loopRoute)
        try context.save()
        await settleDelegateHop(until: "the written line lands") {
            readers.cache.drawnRoute(for: hike)?.coordinates.count == Fixture.loopRoute.count
        }
        let written = try #require(readers.cache.drawnRoute(for: hike))
        #expect(written.revision == first.revision + 1, "a refresh that found nothing new projected nothing")

        let sibling = ModelContext(container)
        let id = hike.id
        let stored = try Fixture.hike(id, in: sibling)
        stored.replaceRoute(with: Self.movedRoute)
        try sibling.save()
        lines.refresh()
        await lines.refreshing?.value
        await settleDelegateHop(until: "the store's line is drawn, coloured and on the widget") {
            Self.isOnMovedRoute(readers.cache.drawnRoute(for: hike)?.coordinates.first)
                && readers.shading.stretches.contains { Self.isOnMovedRoute($0.coordinates.first) }
                && Self.isOnMovedRoute(Self.start(of: SharedStore.load()))
        }
        await readers.tracker.waitForSelectionPublish()
        await readers.autoSave.waitForActivation()
        #expect(readers.shading.describesCurrentLine)
        #expect(try await claims(Self.movedRoute[2], for: hike, key: "selected-line/17/refreshed@2.0"))
    }

    @Test("a line written during a walk leaves the selection made meanwhile to it")
    func aWalkKeepsTheSelectionMadeDuringIt() async throws {
        let walked = Fixture.hike(in: context, title: "Walked")
        let next = Fixture.hike(in: context, title: "Next", route: Fixture.loopRoute)
        try context.save()
        let tracker = readers(reading: SelectedLine()).tracker
        tracker.hikeSelectionChanged(to: walked)
        await tracker.waitForSelectionPublish()
        tracker.walkDidStart(hikeID: walked.id)
        tracker.hikeSelectionChanged(to: next)

        walked.replaceRoute(with: Self.movedRoute)
        try context.save()
        // Ordered after the hop the line's watch enqueued at the write, and
        // then after the comparison that hop may have started.
        await settleDelegateHop()
        await tracker.followedLine?.check?.value
        tracker.walkDidEnd(final: nil)
        await settleDelegateHop(until: "the selection made during the walk is applied") {
            tracker.trackedHikeID == next.id
        }
        await tracker.waitForSelectionPublish()

        #expect(SharedStore.load()?.hikeID == next.id)
    }

    @Test("a hike the store no longer holds reads as an empty line")
    func aDeletedRowReadsAsNothing() async throws {
        let hike = Fixture.hike(in: context)
        try context.save()
        let sibling = ModelContext(container)
        let id = hike.id
        let stored = try Fixture.hike(id, in: sibling)
        sibling.delete(stored)
        try sibling.save()

        #expect(await SelectedLine().read(of: hike).route.isEmpty)
    }
}
}
