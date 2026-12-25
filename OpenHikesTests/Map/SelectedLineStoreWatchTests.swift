//
//  SelectedLineStoreWatchTests.swift
//  OpenHikesTests
//
//  A save of the followed hike's row through another context has the selected
//  line looked at again. To this device's store, an edit mirrored in from
//  another device is such a save.
//
//  Here a sibling context saves off the main actor under the mirroring
//  delegate's author. Measured against a Core Data context on SwiftData's own
//  coordinator, that posts what the import posts: one remote change for the
//  store and one history transaction for the row.
//
//  A stand-in reader arms its watch through `SelectedLine` and reads again on
//  every notification, as the app's readers do. The fetches are counted
//  because each one decodes the stored line.
//

import CoreData
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing

@Suite("Selected line store watch")
struct SelectedLineStoreWatchTests {
    /// One way another device can replace the line. Only the whole line shows
    /// each: the points moved, only their heights, or only a pause.
    enum Edit: String, CaseIterable, Sendable {
        case moved = "moved"
        case heights = "heights"
        case pause = "pause"

        var route: [RouteCoordinate] {
            SelectedLineStoreWatchTests.original.enumerated().map { index, point in
                var point = point
                switch self {
                case .moved: point.longitude += 0.01
                case .heights: point.elevation = (point.elevation ?? 0) + 120
                case .pause: point.boundary = index == 3 ? .paused : nil
                }
                return point
            }
        }
    }

    nonisolated static let original = (0..<6).map { index in
        RouteCoordinate(
            latitude: 47.63,
            longitude: 12.86 + Double(index) * 0.001,
            elevation: 500 + Double(index) * 10
        )
    }

    private struct Stage {
        let container: ModelContainer
        let hike: Hike
        let neighbor: Hike
        let lines: SelectedLine
        let fetches: StoreWatchFetchLog
        let reader: StoreWatchReader
        let looks: LookCount
        let watch: SelectedLineStoreWatch
        let checked: Int
    }

    /// A saved hike as the app selects one: read by a reader, then followed
    /// from the moment that read began, with a neighbor in the same store.
    /// Autosave is off, so an edit stays unsaved until a test saves it.
    /// `holding` names the selected line's fetches to hold, the selection's
    /// own read being the first.
    private func stage(
        making: StoreHistoryCheck.Making? = nil,
        holding: Set<Int> = []
    ) async throws -> Stage {
        // On disk, as the app opens them: the in-memory store was measured to
        // keep a different history of an identical write.
        let container = try Scratch.container()
        let main = container.mainContext
        let hike = Fixture.hike(in: main, title: "Followed", route: Self.original)
        let neighbor = Fixture.hike(in: main, title: "Neighbor", route: Self.original)
        try await RemoteChangeLog.save(main, settling: hike)
        let fetches = StoreWatchFetchLog(holding: holding)
        let lines = SelectedLine(fetch: fetches.fetch)
        let reader = StoreWatchReader(lines, reading: hike)
        _ = await reader.line
        let looks = LookCount()
        let watch = SelectedLineStoreWatch(making: making ?? StoreHistoryCheck.answer) {
            looks.record()
            lines.refresh()
        }
        watch.follow(hike, since: try #require(lines.readBegan(for: hike)))
        await settleDelegateHop(until: "the watch has caught up with the hike") { watch.isSettled }
        return Stage(
            container: container,
            hike: hike,
            neighbor: neighbor,
            lines: lines,
            fetches: fetches,
            reader: reader,
            looks: looks,
            watch: watch,
            checked: watch.completedChecks
        )
    }

    /// Saves as the mirroring import does: off the main actor, under its
    /// author.
    @concurrent
    nonisolated static func saveElsewhere(
        _ hikeID: UUID,
        in container: ModelContainer,
        _ edit: @Sendable (Hike) -> Void
    ) async throws {
        let context = ModelContext(container)
        context.author = "NSCloudKitMirroringDelegate.import"
        let hike = try Fixture.hike(hikeID, in: context)
        edit(hike)
        try context.save()
    }

    @concurrent
    nonisolated private static func storedLine(
        of hikeID: UUID,
        in container: ModelContainer
    ) async throws -> [RouteCoordinate] {
        try Fixture.hike(hikeID, in: ModelContext(container)).route
    }

    /// Waits until a check has landed after the first `checks`, with nothing
    /// queued behind it, and for any look it started.
    private func settle(_ stage: Stage, after checks: Int) async {
        await settleDelegateHop(until: "the watch has checked the store") {
            stage.watch.completedChecks > checks && stage.watch.isSettled
        }
        await stage.lines.refreshing?.value
    }

    @Test("a line saved elsewhere reaches the selected line's reader, once", arguments: Edit.allCases)
    func aLineSavedElsewhereReachesTheReader(edit: Edit) async throws {
        let stage = try await stage()
        let route = edit.route

        try await Self.saveElsewhere(stage.hike.id, in: stage.container) { $0.replaceRoute(with: route) }
        await settleDelegateHop(until: "the reader hears of the new line") { stage.reader.heard == 1 }
        await settle(stage, after: stage.checked)

        #expect(await stage.reader.line == route)
        #expect(stage.hike.route == route, "the main context's copy holds the stored line")
        #expect(stage.looks.count == 1)
        #expect(stage.reader.heard == 1)
        #expect(stage.fetches.ranOnMainThread == [false, false], "the selection's read, then the refresh's")
    }

    /// The line is written back with a rename and never alone: in 15 of 80
    /// saves of an unchanged line on iOS 27, and 11 of 80 on 18.6, the store
    /// recorded no transaction, so there was nothing to look at.
    @Test("a rename saved elsewhere is looked at, and hands out nothing", arguments: [false, true])
    func aRenameHandsOutNothing(writingTheLineBack: Bool) async throws {
        let stage = try await stage()

        try await Self.saveElsewhere(stage.hike.id, in: stage.container) { hike in
            hike.title = "Renamed elsewhere"
            if writingTheLineBack { hike.replaceRoute(with: Self.original) }
        }
        await settle(stage, after: stage.checked)

        #expect(stage.looks.count == 1, "the hike's row was saved, and history cannot say which column")
        #expect(stage.reader.heard == 0)
    }

    @Test("another hike's line saved elsewhere is not looked at")
    func anotherHikesSaveIsNotLookedAt() async throws {
        let stage = try await stage()
        let moved = Edit.moved.route

        try await Self.saveElsewhere(stage.neighbor.id, in: stage.container) { $0.replaceRoute(with: moved) }
        await settle(stage, after: stage.checked)

        #expect(stage.looks.count == 0)
        #expect(stage.fetches.count == 1, "only the selection's read")
    }

    @Test("a check reads only what is new: another hike's save after a looked-at line looks at nothing")
    func aCheckStartsAfterTheLastOne() async throws {
        let stage = try await stage()
        let moved = Edit.moved.route
        try await Self.saveElsewhere(stage.hike.id, in: stage.container) { $0.replaceRoute(with: moved) }
        await settleDelegateHop(until: "the reader hears of the new line") { stage.reader.heard == 1 }
        await settle(stage, after: stage.checked)
        let checks = stage.watch.completedChecks

        try await Self.saveElsewhere(stage.neighbor.id, in: stage.container) { $0.title = "Renamed elsewhere" }
        await settle(stage, after: checks)

        #expect(stage.looks.count == 1, "the line's transaction is behind the token now")
    }

    @Test("a save of the other store, or of a hike no longer followed, starts no check")
    func savesThatCannotMatterStartNoCheck() async throws {
        let stage = try await stage()
        let moved = Edit.moved.route
        let changes = RemoteChangeLog()
        changes.start()
        defer { changes.stop() }
        let hikesStore = try #require(stage.hike.persistentModelID.storeIdentifier)
        let hikesHandled = stage.watch.handledChanges(of: hikesStore)

        // A device-local field: this save creates its row, and with it the
        // unmirrored store.
        stage.hike.autoSavedTileKeys = ["osm/1/0/0"]
        try stage.container.mainContext.save()
        let localStore = try #require(stage.hike.localState?.persistentModelID.storeIdentifier)
        #expect(localStore != hikesStore, "precondition: two stores")
        await settleDelegateHop(until: "the local store's change is delivered") { changes.posted(localStore) }
        // The watch's own word that it is done with each change. Another
        // observer can hear the same post while the watch's is still to run on
        // the posting thread. This store is written for the first time here,
        // so the log heard every change of it that the watch handled.
        await settleDelegateHop(until: "the watch has handled the local store's change") {
            stage.watch.handledChanges(of: localStore) >= changes.postCount(localStore)
        }
        #expect(stage.watch.isSettled && stage.watch.completedChecks == stage.checked, "no check of its own")
        #expect(stage.watch.deliveredChanges == 0, "dropped on the thread that posted it")

        stage.watch.stopFollowing()
        try await Self.saveElsewhere(stage.hike.id, in: stage.container) { $0.replaceRoute(with: moved) }
        await settleDelegateHop(until: "the hike store's change is delivered") { changes.posted(hikesStore) }
        await settleDelegateHop(until: "the watch has handled every change of the hike store") {
            stage.watch.handledChanges(of: hikesStore) - hikesHandled >= changes.postCount(hikesStore)
        }
        #expect(stage.watch.isSettled && stage.watch.completedChecks == stage.checked, "no check of its own")
        #expect(stage.watch.deliveredChanges == 0)
        #expect(stage.looks.count == 0)
    }

    @Test("a hike the watch moved on from is not looked at")
    func aHikeNoLongerFollowedIsNotLookedAt() async throws {
        let stage = try await stage()
        let moved = Edit.moved.route
        stage.watch.follow(stage.neighbor, since: .now)
        await settleDelegateHop(until: "the watch has caught up with the neighbor") { stage.watch.isSettled }
        let checks = stage.watch.completedChecks

        try await Self.saveElsewhere(stage.hike.id, in: stage.container) { $0.replaceRoute(with: moved) }
        await settle(stage, after: checks)

        #expect(stage.looks.count == 0)
        #expect(stage.hike.route == Self.original, "and its copy is left as it was")
    }

    @Test("a check overtaken by a change of selection, or by letting go, changes nothing", arguments: [false, true])
    func aCheckOvertakenChangesNothing(lettingGo: Bool) async throws {
        let held = HeldStoreCheck()
        let stage = try await stage(making: held.making)
        let moved = Edit.moved.route
        held.gate.close()

        try await Self.saveElsewhere(stage.hike.id, in: stage.container) { $0.replaceRoute(with: moved) }
        await settleDelegateHop(until: "the check is in flight") { held.gate.waiting == 1 }
        if lettingGo {
            stage.watch.stopFollowing()
        } else {
            stage.watch.follow(stage.neighbor, since: .now)
        }
        held.gate.open()
        await settle(stage, after: stage.checked)

        #expect(stage.looks.count == 0)
        #expect(stage.hike.route == Self.original, "the hike left behind is not refreshed")
        #expect(stage.reader.heard == 0)
    }

    @Test("an unsaved edit holds the look until it saves, and the store's line then wins")
    func anUnsavedEditWaitsForItsSave() async throws {
        let stage = try await stage()
        let moved = Edit.moved.route
        stage.hike.tintHex = "#FF0000"

        try await Self.saveElsewhere(stage.hike.id, in: stage.container) { $0.replaceRoute(with: moved) }
        await settle(stage, after: stage.checked)
        #expect(stage.looks.count == 0, "a fetch cannot refresh a hike with unsaved changes")
        #expect(stage.hike.route == Self.original)

        try stage.container.mainContext.save()
        await settle(stage, after: stage.checked + 1)

        // Measured on iOS 18.6 and 27: that save writes its snapshot's line
        // back, so the store ends on the original and nothing new reaches the
        // reader. Should a later SwiftData keep the received line, it reaches
        // the reader. Either way the reader and the hike hold what the store
        // holds.
        let stored = try await Self.storedLine(of: stage.hike.id, in: stage.container)
        #expect(stage.looks.count == 1)
        #expect(stage.hike.route == stored)
        #expect(await stage.reader.line == stored)
        #expect(stage.reader.heard == (stored == Self.original ? 0 : 1))
    }

    @Test(
        "a line written through the main context is drawn once, and looked at once a token is held",
        arguments: [false, true]
    )
    func aLocalWriteIsDrawnOnce(afterAnImport: Bool) async throws {
        let stage = try await stage()
        let moved = Edit.moved.route
        var checks = stage.checked
        if afterAnImport {
            try await Self.saveElsewhere(stage.hike.id, in: stage.container) { $0.title = "Renamed elsewhere" }
            await settle(stage, after: checks)
            checks = stage.watch.completedChecks
        }
        let looks = stage.looks.count

        stage.hike.replaceRoute(with: moved)
        try stage.container.mainContext.save()
        await settle(stage, after: checks)

        // The main context writes under no author, so only a check that holds
        // a token, which an import gives it, reads its save.
        #expect(stage.looks.count == looks + (afterAnImport ? 1 : 0))
        #expect(stage.reader.heard == 1, "heard once, from the write itself")
        #expect(await stage.reader.line == moved)
    }

    @Test("two lines saved in a row end with the reader holding the second")
    func linesSavedInARowEndOnTheLast() async throws {
        let stage = try await stage()
        let moved = Edit.moved.route
        let heights = Edit.heights.route

        try await Self.saveElsewhere(stage.hike.id, in: stage.container) { $0.replaceRoute(with: moved) }
        try await Self.saveElsewhere(stage.hike.id, in: stage.container) { $0.replaceRoute(with: heights) }
        await settleDelegateHop(until: "the hike holds the second line") {
            stage.watch.isSettled && stage.reader.heard > 0 && stage.hike.route == heights
        }
        await stage.lines.refreshing?.value

        #expect(await stage.reader.line == heights)
    }

    /// The first look has read its row before the second line is saved, and is
    /// let land first, so both are out at once.
    @Test("a line saved while the one before is still being looked at is the line the reader ends with")
    func aLineSavedDuringALookEndsOnIt() async throws {
        let stage = try await stage(holding: [2, 3])
        let moved = Edit.moved.route
        let heights = Edit.heights.route

        try await Self.saveElsewhere(stage.hike.id, in: stage.container) { $0.replaceRoute(with: moved) }
        await settleDelegateHop(until: "the first look has read its row") { stage.fetches.held == 1 }
        try await Self.saveElsewhere(stage.hike.id, in: stage.container) { $0.replaceRoute(with: heights) }
        await settleDelegateHop(until: "the second save is looked at") {
            stage.looks.count == 2 && stage.watch.isSettled
        }
        stage.fetches.open(2)
        await settleDelegateHop(until: "the reader is handed the first line") { stage.reader.heard == 1 }
        stage.fetches.open(3)
        await settleDelegateHop(until: "the reader is handed the second line") { stage.reader.heard == 2 }
        await stage.lines.refreshing?.value

        #expect(await stage.reader.line == heights)
    }

    /// A line saved while nothing is followed moves no revision and its post
    /// is dropped, so the read the readers get back is the old one.
    @Test("a line saved elsewhere while the hike was let go reaches the reader once it is followed again")
    func aLineSavedWhileLetGoIsLookedAtOnReturn() async throws {
        let stage = try await stage()
        let moved = Edit.moved.route
        stage.watch.stopFollowing()

        try await Self.saveElsewhere(stage.hike.id, in: stage.container) { $0.replaceRoute(with: moved) }
        stage.watch.follow(stage.hike, since: try #require(stage.lines.readBegan(for: stage.hike)))
        await settleDelegateHop(until: "the reader hears of the line saved meanwhile") { stage.reader.heard == 1 }
        await settle(stage, after: stage.checked)

        #expect(await stage.reader.line == moved)
        #expect(stage.hike.route == moved, "the main context's copy holds it too")
    }
}

/// The selected line's fetches, and whether each ran on the main thread. A
/// held call, counting from one, reads its row and then waits for the test to
/// open it.
nonisolated private final class StoreWatchFetchLog: Sendable {
    private let threads = Mutex<[Bool]>([])
    private let holds = Mutex(0)
    private let gates: [Int: DispatchSemaphore]

    init(holding calls: Set<Int>) {
        gates = Dictionary(uniqueKeysWithValues: calls.map { ($0, DispatchSemaphore(value: 0)) })
    }

    var count: Int { threads.withLock { $0.count } }
    var ranOnMainThread: [Bool] { threads.withLock { $0 } }
    var held: Int { holds.withLock { $0 } }

    func fetch(_ context: ModelContext, _ id: PersistentIdentifier) throws -> Hike? {
        let call = threads.withLock { calls in
            calls.append(Thread.isMainThread)
            return calls.count
        }
        let hike = try SelectedLine.fetchHike(context, id)
        guard let gate = gates[call] else { return hike }
        // The line as this read found it, before anything saved later.
        _ = hike?.route
        holds.withLock { $0 += 1 }
        gate.wait()
        return hike
    }

    func open(_ call: Int) { gates[call]?.signal() }
}

/// Reads as the app's readers do: the watch armed first, then the line, and
/// both again whenever the watch hears of a new line.
private final class StoreWatchReader {
    private let lines: SelectedLine
    private let hike: Hike
    private var write: SelectedLine.Write?
    private(set) var heard = 0
    private(set) var read: SelectedLine.Read?

    init(_ lines: SelectedLine, reading hike: Hike) {
        self.lines = lines
        self.hike = hike
        follow()
    }

    var line: [RouteCoordinate] {
        get async { await read?.route ?? [] }
    }

    private func follow() {
        write = lines.watch(hike) { [weak self] write in self?.lineDidChange(write) }
        read = lines.read(of: hike)
    }

    private func lineDidChange(_ write: SelectedLine.Write) {
        guard write === self.write else { return }
        heard += 1
        follow()
    }
}

/// Every remote change posted while a test runs, by store, so a test can wait
/// for the one it caused. Other suites that follow a hike in the store use it
/// too.
final class RemoteChangeLog {
    nonisolated private final class Stores: Sendable {
        private let ids = Mutex<[String]>([])

        func append(_ id: String) { ids.withLock { $0.append(id) } }

        func contains(_ id: String) -> Bool { ids.withLock { $0.contains(id) } }

        func count(_ id: String) -> Int { ids.withLock { $0.count { $0 == id } } }
    }

    private let stores = Stores()
    private var observer: (any NSObjectProtocol)?

    func start() {
        let seen = stores
        observer = NotificationCenter.default.addObserver(
            forName: .NSPersistentStoreRemoteChange,
            object: nil,
            queue: nil
        ) { notification in
            guard let store = notification.userInfo?[NSStoreUUIDKey] as? String else { return }
            seen.append(store)
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func posted(_ store: String) -> Bool { stores.contains(store) }

    func postCount(_ store: String) -> Int { stores.count(store) }

    /// Saves `context` and waits until the change that posts for `hike`'s
    /// store has been delivered. The store posts it off the main thread after
    /// the save returns, so it could otherwise reach a watch armed a moment
    /// later.
    static func save(_ context: ModelContext, settling hike: Hike) async throws {
        let log = RemoteChangeLog()
        log.start()
        defer { log.stop() }
        try context.save()
        let store = try #require(hike.persistentModelID.storeIdentifier)
        await settleDelegateHop(until: "the save's remote change is delivered") { log.posted(store) }
    }
}

private final class LookCount {
    private(set) var count = 0

    func record() { count += 1 }
}
