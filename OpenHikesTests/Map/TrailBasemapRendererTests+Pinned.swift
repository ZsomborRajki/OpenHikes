//
//  TrailBasemapRendererTests+Pinned.swift
//  OpenHikesTests
//
//  A widget pinned to a trail draws that trail whatever the app has selected,
//  so its map has to survive the selection moving on. The pinned set is
//  injected, because the test host has no placed widgets.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Synchronization
import Testing

extension TrailBasemapRendererTests {
    /// Roughly 1 km north of ``trail``, so the second trail's set cannot be
    /// mistaken for the first's.
    nonisolated private static let northOffsetDegrees = 0.01

    nonisolated private static let trailToTheNorth: [SharedTrailSnapshot.CodableCoordinate] = trail.map { point in
        .init(latitude: point.latitude + northOffsetDegrees, longitude: point.longitude)
    }

    private static func renderer(
        pinned: PinnedTrails,
        render: TrailBasemapRenderer.Render? = nil
    ) -> TrailBasemapRenderer {
        TrailBasemapRenderer(
            render: render ?? { input in Self.rendered(for: input) },
            pinnedHikeIDs: { pinned }
        )
    }

    @Test("a pinned trail keeps its map when another trail is selected")
    func pinnedMapSurvivesASelection() async throws {
        let pinned = UUID()
        let selected = UUID()
        let renders = Mutex(0)
        let renderer = Self.renderer(pinned: .known([pinned])) { input in
            renders.withLock { $0 += 1 }
            return Self.rendered(for: input)
        }

        await renderer.refreshPinned(hikeID: pinned, polyline: Self.trail)
        let pinnedSet = try #require(SharedStore.loadBasemapSet(for: pinned))
        await renderer.refreshIfNeeded(hikeID: selected, polyline: Self.trailToTheNorth)

        #expect(SharedStore.loadBasemapSet(for: pinned) == pinnedSet)
        #expect(SharedStore.loadBasemapSet(for: selected) != nil)
        #expect(renders.withLock { $0 } == 2 * Self.everyImage.count, "a trail is rendered once, the pinned one too")
        Self.expectConsistentStore(for: [pinned, selected], "after selecting past a pinned trail")
    }

    /// Its set came from the selection's pass, so it is the next selection's
    /// prune that has to spare it.
    @Test("a trail's map outlives its selection once a widget is pinned to it")
    func selectedThenPinnedMapSurvives() async {
        let first = UUID()
        let second = UUID()
        let renderer = Self.renderer(pinned: .known([first]))

        await renderer.refreshIfNeeded(hikeID: first, polyline: Self.trail)
        await renderer.refreshIfNeeded(hikeID: second, polyline: Self.trailToTheNorth)

        #expect(SharedStore.loadBasemapSet(for: first) != nil)
        #expect(SharedStore.loadBasemapSet(for: second) != nil)
        Self.expectConsistentStore(for: [first, second], "after the selection left a pinned trail")
    }

    @Test("deselecting spares a pinned trail's map")
    func deselectingSparesThePinnedMap() async {
        let pinned = UUID()
        let selected = UUID()
        let renderer = Self.renderer(pinned: .known([pinned]))
        await renderer.refreshPinned(hikeID: pinned, polyline: Self.trail)
        await renderer.refreshIfNeeded(hikeID: selected, polyline: Self.trailToTheNorth)

        await renderer.invalidate()

        #expect(SharedStore.loadBasemapSet(for: pinned) != nil)
        #expect(SharedStore.loadBasemapSet(for: selected) == nil)
        Self.expectConsistentStore(for: [pinned, selected], "after deselecting beside a pinned trail")
    }

    /// WidgetKit not answering is not the same as nothing being pinned. A set
    /// kept for nothing costs bytes until the next prune that can tell, and a
    /// pinned one deleted on a guess costs a gray widget and six renders.
    @Test("when the pinned trails are unknown, no other trail's map is dropped")
    func unknownPinsDropNothing() async {
        let earlier = UUID()
        let later = UUID()
        let renderer = Self.renderer(pinned: .unknown)

        await renderer.refreshIfNeeded(hikeID: earlier, polyline: Self.trail)
        await renderer.refreshIfNeeded(hikeID: later, polyline: Self.trailToTheNorth)
        await renderer.invalidate()

        #expect(SharedStore.loadBasemapSet(for: earlier) != nil)
        #expect(SharedStore.loadBasemapSet(for: later) != nil)
        Self.expectConsistentStore(for: [earlier, later], "after pruning blind")
    }

    /// As at a launch, where the sweep renders a pinned trail beside the restored
    /// selection. Here that renders, and is deselected, inside the pinned pass's
    /// first snapshot.
    @Test("a pinned render is not overtaken by the selection or by a deselection")
    func pinnedRenderIsNotOvertaken() async throws {
        let pinned = UUID()
        let selected = UUID()
        let slot = Mutex<TrailBasemapRenderer?>(nil)
        let interrupted = Mutex(false)
        let renderer = Self.renderer(pinned: .known([pinned])) { input in
            let isFirst = interrupted.withLock { done in
                defer { done = true }
                return !done
            }
            if isFirst, let renderer = slot.withLock({ $0 }) {
                await renderer.refreshIfNeeded(hikeID: selected, polyline: Self.trailToTheNorth)
                await renderer.invalidate()
            }
            return Self.rendered(for: input)
        }
        slot.withLock { $0 = renderer }

        await renderer.refreshPinned(hikeID: pinned, polyline: Self.trail)

        let published = try #require(SharedStore.loadBasemapSet(for: pinned))
        #expect(
            Set(published.images.map { Self.Image($0.variant, $0.appearance) }) == Set(Self.everyImage)
        )
        #expect(SharedStore.loadBasemapSet(for: selected) == nil)
        Self.expectConsistentStore(for: [pinned, selected], "after a selection inside a pinned render")
    }

    @Test("the sweep's prune keeps the trails it names and drops the rest")
    func sweepPruneKeepsNamedTrails() async {
        let kept = UUID()
        let dropped = UUID()
        let renderer = Self.renderer(pinned: .known([kept, dropped]))
        await renderer.refreshPinned(hikeID: kept, polyline: Self.trail)
        await renderer.refreshPinned(hikeID: dropped, polyline: Self.trailToTheNorth)

        await renderer.prune(keeping: [kept])

        #expect(SharedStore.loadBasemapSet(for: kept) != nil)
        #expect(SharedStore.loadBasemapSet(for: dropped) == nil)
        Self.expectConsistentStore(for: [kept, dropped], "after the sweep's prune")
    }

    /// A hike can be deleted while the launch's sweep, or its own selection,
    /// has its map under way.
    @Test("a deleted trail's map is not filed by the render under way", arguments: [false, true])
    func deletedTrailsRenderFilesNothing(isPinned: Bool) async {
        let deleted = UUID()
        let slot = Mutex<TrailBasemapRenderer?>(nil)
        let renders = Mutex(0)
        let renderer = Self.renderer(pinned: .known([deleted])) { input in
            let count = renders.withLock { renders in
                renders += 1
                return renders
            }
            if count == 2, let renderer = slot.withLock({ $0 }) { await renderer.discard(deleted) }
            return Self.rendered(for: input)
        }
        slot.withLock { $0 = renderer }

        if isPinned {
            await renderer.refreshPinned(hikeID: deleted, polyline: Self.trail)
        } else {
            await renderer.refreshIfNeeded(hikeID: deleted, polyline: Self.trail)
        }

        #expect(SharedStore.loadBasemapSet(for: deleted) == nil)
        #expect(renders.withLock { $0 } == 2, "and nothing more is drawn for it")
        Self.expectConsistentStore(for: [deleted], "after a deletion inside a render")
    }

    /// It read the trail before the deletion took it.
    @Test("nor by one that comes to the renderer after the deletion")
    func lateRenderFilesNothing() async {
        let hikeID = UUID()
        defer { SharedStore.clearTrailSnapshot(for: hikeID) }
        let renderer = TrailBasemapRenderer(
            render: { input in Self.rendered(for: input) },
            isFiled: TrailBasemapRenderer.isFiled
        )

        await renderer.refreshPinned(hikeID: hikeID, polyline: Self.trail)
        await renderer.refreshIfNeeded(hikeID: hikeID, polyline: Self.trail)
        #expect(SharedStore.loadBasemapSet(for: hikeID) == nil)

        SharedStore.saveTrailSnapshot(
            SharedTrailSnapshot(
                hikeID: hikeID,
                title: "Filed",
                tintHex: "#34C759",
                totalDistanceMeters: 1000,
                polyline: Self.trail
            )
        )
        await renderer.refreshPinned(hikeID: hikeID, polyline: Self.trail)
        #expect(SharedStore.loadBasemapSet(for: hikeID) != nil)
        Self.expectConsistentStore(for: [hikeID], "after a render of a filed trail")
    }

    @Test("a deleted trail's map goes, and no other")
    func deletedTrailsMapGoes() async {
        let deleted = UUID()
        let other = UUID()
        let renderer = Self.renderer(pinned: .known([deleted, other]))
        await renderer.refreshPinned(hikeID: deleted, polyline: Self.trail)
        await renderer.refreshPinned(hikeID: other, polyline: Self.trailToTheNorth)

        await renderer.discard(deleted)

        #expect(SharedStore.loadBasemapSet(for: deleted) == nil)
        #expect(SharedStore.loadBasemapSet(for: other) != nil)
        Self.expectConsistentStore(for: [deleted, other], "after one of two pinned trails was deleted")
    }
}
