//
//  BackgroundDeliveryTests+DeletedHikes.swift
//  OpenHikesTests
//
//  A hike deleted while the feed has something of it under way: its trail must
//  not come back on a widget pinned to it. Through the app's own model and in
//  the sheet's order, where the selection is let go of a pass after the walk.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
@testable import OpenHikesShared
import SwiftData
import SwiftUI
import Synchronization
import Testing

/// Holds the first write of the App Group made off the main thread, past every
/// question it asked beforehand.
nonisolated private final class HeldWrite: Sendable {
    private let root: URL
    private let hasHeld = Mutex(false)
    private let release = DispatchSemaphore(value: 0)

    var isHolding: Bool { hasHeld.withLock(\.self) }

    init(root: URL) {
        self.root = root
    }

    func resolve() -> URL {
        let holds = !Thread.isMainThread && hasHeld.withLock { hasHeld in
            defer { hasHeld = true }
            return !hasHeld
        }
        if holds { release.wait() }
        return root
    }

    func open() { release.signal() }
}

extension BackgroundDeliveryTests {
    /// What still files the hike's trail as it goes.
    enum UnderWay: CaseIterable, Sendable { case fix, selection, walk }

    /// The app over a store on disk, as `SelectedLineStoreWatchTests` needs it
    /// for a deletion on another device.
    private final class Stage {
        let model: OpenHikesModel
        var selected: Hike?
        private let photos = HikePhotoStore(storageRoot: Scratch.path())

        var tracker: BackgroundTrailTracker { model.backgroundTracker }
        private var context: ModelContext { model.container.mainContext }

        init(lines: SelectedLine = SelectedLine(), startupIssue: StorageStartupIssue? = nil) throws {
            model = Fixture.appModel(
                in: try Scratch.container(),
                tiles: TileSandbox(),
                lines: lines,
                startupIssue: startupIssue
            )
        }

        func saveHike(route: [RouteCoordinate] = Fixture.ridgeRoute) async throws -> Hike {
            let hike = Fixture.hike(in: context, route: route)
            try await RemoteChangeLog.save(context, settling: hike)
            return hike
        }

        func redraw(_ hike: Hike, along route: [RouteCoordinate]) throws {
            hike.replaceRoute(with: route)
            try context.save()
        }

        /// The tracker's part of a selection, which the model leaves out of a
        /// test.
        func select(_ hike: Hike?) {
            selected = hike
            tracker.hikeSelectionChanged(to: hike)
        }

        func settle() async {
            await tracker.waitForLiveFixPublish()
            await tracker.waitForSelectionPublish()
        }

        func begin(_ underWay: UnderWay, on hike: Hike) throws {
            let profile = RouteProfile(route: hike.route)
            switch underWay {
            case .fix:
                let match = try #require(profile.nearestPoint(to: profile.coordinates[2]))
                tracker.publishLiveFix(hike: hike, profile: profile, match: match)
            case .selection:
                select(hike)
            case .walk:
                #expect(model.walkSession.start(hike: hike, profile: profile))
            }
        }

        /// As the map's sheet deletes a hike.
        func deleteHere(_ hike: Hike) {
            let hikeID = hike.id
            let outcome = HikeDeletion.delete(
                hike,
                among: [hike],
                autoSave: model.autoSaveController,
                storageIsDurable: model.storageIsDurable,
                store: photos
            )
            guard case .committed = outcome else {
                Issue.record("the deletion was refused")
                return
            }
            letGo(of: hikeID)
        }

        /// As iCloud's import deletes one, let go of once the app finds out.
        func deleteElsewhere(_ hikeID: UUID) async throws {
            let gone = model.hikesFoundGone.events()
            let letGo = Task {
                for await found in gone {
                    self.letGo(of: found)
                    return
                }
            }
            defer { letGo.cancel() }
            try await importDeletion(of: hikeID)
            await settleDelegateHop(until: "the hike is let go of") { self.selected == nil }
        }

        func importDeletion(of hikeID: UUID) async throws {
            try await SelectedLineStoreWatchTests.saveElsewhere(hikeID, in: model.container) { stored in
                stored.modelContext?.delete(stored)
            }
        }

        private func letGo(of hikeID: UUID) {
            model.letGo(
                ofDeletedHike: hikeID,
                selectedHike: Binding(get: { self.selected }, set: { self.selected = $0 }),
                sheet: SheetPresentation(detent: .medium),
                highlight: RouteHighlight()
            )
        }
    }

    @Test("a deleted hike's trail is not filed again by what was under way", arguments: UnderWay.allCases)
    func deletedHereStaysDeleted(underWay: UnderWay) async throws {
        let held = HeldLineFetch(holding: 1, onceRead: true)
        defer { held.open() }
        let stage = try Stage(lines: underWay == .selection ? SelectedLine(fetch: held.fetch) : SelectedLine())
        let hike = try await stage.saveHike()
        let hikeID = hike.id
        if underWay != .selection {
            stage.select(hike)
            await stage.settle()
            try #require(SharedStore.hasTrailSnapshot(for: hikeID))
        }

        try stage.begin(underWay, on: hike)
        if underWay == .selection {
            await settleDelegateHop(until: "the selection's line has been read") { held.isHolding }
        }
        stage.deleteHere(hike)
        held.open()
        await stage.settle()
        stage.select(stage.selected)
        await stage.settle()

        #expect(!SharedStore.hasTrailSnapshot(for: hikeID))
        #expect(SharedStore.load() == nil)
    }

    /// The walk looks at the store as well, and either can be the first to find
    /// the hike gone.
    @Test("nor is that of a hike deleted on another device during its walk", arguments: [false, true])
    func deletedElsewhereStaysDeleted(walkFindsOut: Bool) async throws {
        let stage = try Stage()
        let hike = try await stage.saveHike()
        let hikeID = hike.id
        stage.select(hike)
        await stage.settle()
        try stage.begin(.walk, on: hike)
        await stage.settle()
        try #require(SharedStore.loadTrailSnapshot(for: hikeID)?.walk != nil)
        if !walkFindsOut {
            stage.model.walkSession.hikeWatch.fetch = { _, _ in throw CocoaError(.fileReadUnknown) }
        }
        stage.model.selectedHikeDidChange(to: hike)
        await settleDelegateHop(until: "the hike is followed") { stage.model.selectedLineStoreWatch.isSettled }

        try await stage.deleteElsewhere(hikeID)
        await stage.settle()
        stage.select(stage.selected)
        await stage.settle()

        #expect(!SharedStore.hasTrailSnapshot(for: hikeID))
        #expect(SharedStore.load() == nil)
    }

    /// Selected again by the comparison, the hike would be published under a
    /// revision of its own.
    @Test("nor by a comparison of its line with a new one")
    func comparedLineIsNotPublished() async throws {
        let held = HeldLineFetch(holding: 2, onceRead: true)
        defer { held.open() }
        let stage = try Stage(lines: SelectedLine(fetch: held.fetch))
        let hike = try await stage.saveHike()
        let hikeID = hike.id
        stage.select(hike)
        await stage.settle()
        try stage.redraw(hike, along: Fixture.loopRoute)
        await settleDelegateHop(until: "the new line has been read") { held.isHolding }
        let comparison = try #require(stage.tracker.followedLine?.check)

        stage.deleteHere(hike)
        held.open()
        await comparison.value
        await stage.settle()

        #expect(!SharedStore.hasTrailSnapshot(for: hikeID))
        #expect(stage.tracker.trackedHikeID == nil)
    }

    /// Only the selected hike is looked for by the app itself.
    @Test("nor is that of a walked hike deleted on another device with another one selected")
    func onlyTheWalkFindsOut() async throws {
        let stage = try Stage()
        let hike = try await stage.saveHike()
        let hikeID = hike.id
        let other = try await stage.saveHike(route: Fixture.loopRoute)
        stage.select(hike)
        await stage.settle()
        try stage.begin(.walk, on: hike)
        stage.select(other)
        await stage.settle()
        try #require(SharedStore.loadTrailSnapshot(for: hikeID)?.walk != nil)

        try await stage.importDeletion(of: hikeID)
        await settleDelegateHop(until: "the walk ends") { stage.model.walkSession.walkedHikeID == nil }
        await stage.settle()

        #expect(!SharedStore.hasTrailSnapshot(for: hikeID))
        #expect(SharedStore.load()?.hikeID == other.id)
    }

    /// The selection never changes here, so nothing but the deletion says that
    /// the walk's end is late. One that cannot be read publishes nothing, and
    /// the widget must not stay with the walk.
    @Test(
        "a walked hike that is deleted with another one selected gives the widget to that one",
        arguments: [true, false]
    )
    func deletedBesideASelection(isReadable: Bool) async throws {
        let stage = try Stage()
        let hike = try await stage.saveHike()
        let hikeID = hike.id
        let other = try await stage.saveHike(route: Fixture.loopRoute)
        stage.select(hike)
        await stage.settle()
        try stage.begin(.walk, on: hike)
        stage.select(other)
        await stage.settle()
        try #require(SharedStore.load()?.hikeID == hikeID, "the walk holds the widget")
        if !isReadable {
            stage.tracker.fetchSelectedHike = { _, _ in throw CocoaError(.fileReadUnknown) }
        }

        stage.deleteHere(hike)
        await stage.settle()

        #expect(!SharedStore.hasTrailSnapshot(for: hikeID))
        #expect(SharedStore.load()?.hikeID == (isReadable ? other.id : nil))
        #expect(stage.tracker.trackedHikeID == other.id)
    }

    /// The deletion clears the files on the main actor, where it cannot wait
    /// for the writer.
    @Test("a trail being written as its files are cleared is cleared once more, and the widgets redrawn")
    func writeUnderWayIsClearedBehind() async throws {
        let hike = try fixture.saveHike()
        let reloads = WidgetReloadSpy()
        let tracker = BackgroundTrailTracker(
            container: fixture.context.container,
            monitor: fixture.monitor,
            defaults: defaults,
            widgetReload: reloads.reload
        )
        let write = HeldWrite(root: try Scratch.folder())
        defer { write.open() }
        await SharedStore.$containerOverride.withValue(SharedStore.ContainerOverride { write.resolve() }) {
            tracker.hikeSelectionChanged(to: hike)
            await settleDelegateHop(until: "the trail is being written") { write.isHolding }

            HikeDeletion.clearWidgets(of: hike.id)
            let coverage = UnitMercatorRect(originX: 0.5, originY: 0.3, width: 0.01, height: 0.01)
            SharedStore.saveBasemapSet(TrailBasemapSet(hikeID: hike.id, coverage: coverage, images: []))
            tracker.letGo(ofDeletedHike: hike.id)
            write.open()
            await tracker.waitForLiveFixPublish()

            #expect(!SharedStore.hasTrailSnapshot(for: hike.id))
            #expect(SharedStore.load() == nil)
            #expect(SharedStore.loadBasemapSet(for: hike.id) == nil, "nor a map that landed meanwhile")
            #expect(reloads.count == 1, "asked for only where there was a trail to clear, so the write landed")
        }
    }

    /// One of the hikes that launch could not open can have the same id: see
    /// ``HikeDeletion``.
    @Test("a launch that could not open its hikes keeps the trail, and takes the walk off it")
    func temporaryStorageKeepsTheTrail() async throws {
        let stage = try Stage(startupIssue: StorageStartupIssue(underlyingDescription: "corrupt"))
        let hike = try await stage.saveHike()
        let hikeID = hike.id
        defer { SharedStore.clearTrailSnapshot(for: hikeID) }
        stage.select(hike)
        await stage.settle()
        try stage.begin(.walk, on: hike)
        await stage.settle()
        try #require(SharedStore.loadTrailSnapshot(for: hikeID)?.walk != nil)

        stage.deleteHere(hike)
        await stage.settle()

        let kept = try #require(SharedStore.loadTrailSnapshot(for: hikeID))
        #expect(kept.walk == nil)
    }
}
