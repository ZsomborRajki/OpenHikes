//
//  TrailBasemapRendererTests+Overlap.swift
//  OpenHikesTests
//
//  Overlapping render passes. `TrailBasemapRenderer` serializes but does not
//  queue: it suspends at every snapshot and another call enters there, so
//  `inFlight` and `generation` are all that keeps the App Group container
//  readable.
//
//  `supersedingRenderer(...)` scripts where the older pass is suspended and
//  what the newer one manages to do.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Synchronization
import Testing

extension TrailBasemapRendererTests {
    /// About 1 km of latitude: far enough that the older pass's manifest
    /// cannot be taken for ``neighboringTrail``'s.
    nonisolated private static let neighborOffsetDegrees = 0.01

    /// The second selection, arriving while the first still renders.
    nonisolated private static let neighboringTrail: [SharedTrailSnapshot.CodableCoordinate] = trail.map { point in
        .init(latitude: point.latitude + neighborOffsetDegrees, longitude: point.longitude)
    }

    /// Whether the superseding pass renders anything: the connection can drop
    /// between two selections. Each way, something else has to reclaim the
    /// files the older pass has written.
    private enum NewerPassOutcome {
        case publishes
        case rendersNothing
    }

    /// A renderer that runs a whole second pass inside the `await` of the
    /// older pass's `supersedeBefore`-th snapshot.
    private static func supersedingRenderer(
        newerHike: UUID,
        supersedeBefore renderCount: Int,
        newerPass outcome: NewerPassOutcome
    ) -> TrailBasemapRenderer {
        struct State {
            var renders = 0
            var insideNewerPass = false
        }
        let slot = Mutex<TrailBasemapRenderer?>(nil)
        let state = Mutex(State())

        let renderer = TrailBasemapRenderer { input in
            let (isNewerPass, shouldSupersede) = state.withLock { state -> (Bool, Bool) in
                guard !state.insideNewerPass else { return (true, false) }
                state.renders += 1
                return (false, state.renders == renderCount)
            }
            if isNewerPass {
                switch outcome {
                case .publishes: return rendered(for: input)
                case .rendersNothing: return nil
                }
            }

            if shouldSupersede, let renderer = slot.withLock({ $0 }) {
                state.withLock { $0.insideNewerPass = true }
                await renderer.refreshIfNeeded(hikeID: newerHike, polyline: neighboringTrail)
                state.withLock { $0.insideNewerPass = false }
            }
            return rendered(for: input)
        }
        slot.withLock { $0 = renderer }
        return renderer
    }

    /// At the first snapshot the older pass has written nothing. At the second
    /// it holds an image on disk that no manifest will name, which its own
    /// cleanup or the newer pass's prune has to reclaim.
    @Test(
        "a superseded render cannot publish after the newer render",
        arguments: [1, 2]
    )
    func supersededRenderCannotPublish(supersedeBefore: Int) async throws {
        let olderHike = UUID()
        let newerHike = UUID()
        let renderer = Self.supersedingRenderer(
            newerHike: newerHike,
            supersedeBefore: supersedeBefore,
            newerPass: .publishes
        )

        await renderer.refreshIfNeeded(hikeID: olderHike, polyline: Self.trail)

        let published = try #require(SharedStore.loadBasemapSet(for: newerHike))
        #expect(published.coverage == UnitMercatorRect(bounding: Self.neighboringTrail))
        #expect(SharedStore.loadBasemapSet(for: olderHike) == nil)
        #expect(
            Self.Container.fileNames == Set(published.images.map(\.fileName)),
            "the superseded pass left its partial write behind"
        )
        Self.expectConsistentStore(for: [olderHike, newerHike], "after overlapping renders")
    }

    /// Only the older pass's own cleanup `defer` can reclaim its image here:
    /// the newer pass publishes no manifest, so it never prunes, and no
    /// manifest names the file.
    ///
    /// So the directory has to be *empty*. `expectConsistentStore(for:_:)`
    /// would pass on the leak, with no manifest left for the orphan to
    /// contradict.
    @Test("a pass superseded by one that renders nothing still takes its own images back")
    func supersededRenderReclaimsItsOwnImages() async {
        let olderHike = UUID()
        let newerHike = UUID()
        let renderer = Self.supersedingRenderer(
            newerHike: newerHike,
            supersedeBefore: 2,
            newerPass: .rendersNothing
        )

        await renderer.refreshIfNeeded(hikeID: olderHike, polyline: Self.trail)

        #expect(SharedStore.loadBasemapSet(for: olderHike) == nil)
        #expect(SharedStore.loadBasemapSet(for: newerHike) == nil)
        #expect(Self.Container.fileNames.isEmpty, "the abandoned pass leaked the image it had written")
    }

    /// The one interleaving left to the scheduler: four selections racing,
    /// with an `invalidate()` among them. An actor gives no ordering across
    /// suspensions, so which pass wins cannot be asserted, only that the store
    /// is whole.
    @Test("overlapping refreshes never leave the store half-written")
    func overlappingRefreshesLeaveAConsistentStore() async {
        let renderer = TrailBasemapRenderer { input in Self.rendered(for: input) }
        let hikeIDs = (0..<4).map { _ in UUID() }

        await withTaskGroup(of: Void.self) { group in
            for (offset, hikeID) in hikeIDs.enumerated() {
                group.addTask {
                    await renderer.refreshIfNeeded(
                        hikeID: hikeID,
                        polyline: Self.trail.map { point in
                            .init(
                                latitude: point.latitude + Double(offset) / 100,
                                longitude: point.longitude
                            )
                        }
                    )
                }
            }
            group.addTask { await renderer.invalidate() }
        }

        Self.expectConsistentStore(for: hikeIDs, "after an interrupted burst")
    }

    /// The deselect path in `BackgroundTrailTracker`. Unlike a deselect after
    /// a pass has finished, which `invalidateRemovesTheManifestAndTheImages`
    /// covers, this render must never reach the disk.
    @Test("invalidation discards a render suspended at the snapshot boundary")
    func invalidationDiscardsSuspendedRender() async {
        let hikeID = UUID()
        let rendererSlot = Mutex<TrailBasemapRenderer?>(nil)
        let renderer = TrailBasemapRenderer { input in
            await rendererSlot.withLock({ $0 })?.invalidate()
            return Self.rendered(for: input)
        }
        rendererSlot.withLock { $0 = renderer }

        await renderer.refreshIfNeeded(hikeID: hikeID, polyline: Self.trail)

        #expect(SharedStore.loadBasemapSet(for: hikeID) == nil)
        #expect(Self.Container.fileNames.isEmpty)
    }

    /// The render is awaited first, so here the store has to end up empty.
    @Test("a completed render is still dropped by a later invalidate")
    func aCompletedRenderIsStillDroppedByInvalidate() async throws {
        let renderer = TrailBasemapRenderer { input in Self.rendered(for: input) }
        let hikeID = UUID()

        await renderer.refreshIfNeeded(hikeID: hikeID, polyline: Self.trail)
        try #require(SharedStore.loadBasemapSet(for: hikeID) != nil)

        await renderer.invalidate()

        #expect(SharedStore.loadBasemapSet(for: hikeID) == nil)
        #expect(Self.Container.fileNames.isEmpty)
    }
}
