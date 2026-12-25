//
//  SharedHikeCatalogPublisher.swift
//  OpenHikes
//
//  Keeps the App Group's copy of the library in step with the store, and a
//  trail snapshot and a map for every hike a placed widget is pinned to.
//
//  Always a full replace, and not a write for each change: a rename, a delete
//  and an import all change the list from different places, and one missed
//  would leave the copy disagreeing with the library. It is made at launch, and
//  between launches only for the watch
//  (`WatchSessionCoordinator.republishLibrary()`), so a hike saved this session
//  may not be offered until the next one.
//
//  One reading of the library feeds the catalogue, the watch and, at launch,
//  Spotlight, so that what is written together agrees.
//
//  Only pinned trails get a snapshot, because each carries its whole route.
//  The rest are deleted once WidgetKit has said what is pinned, and a pinned
//  one's once the store has said its hike is gone. No answer deletes nothing.
//  A trail pinned since the launch gets its own when the app is next in front,
//  which deletes nothing.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData
#if canImport(WidgetKit)
import WidgetKit
#endif

/// What WidgetKit said about which trails the placed widgets are pinned to. A
/// case and not an optional set, so that no caller can read "no answer" as
/// "none".
nonisolated enum PinnedTrails: Sendable {
    case known(Set<UUID>)
    /// WidgetKit could not answer.
    case unknown
}

nonisolated enum SharedHikeCatalogPublisher {
    private static let logger = Logger(subsystem: "OpenHikes", category: "WidgetCatalog")

    /// The sweeps, one at a time and in the order they were asked for. Side by
    /// side, two would write one trail twice, and the launch's prune, which goes
    /// by the pins it read as it began, would take the file of a later one.
    private static let sweeps = SerialAsyncQueue(priority: .utility)
    /// The pinned trails' maps, one at a time. Not in ``sweeps``, because a map
    /// waits on the network, and the next trail's file must not wait on a map.
    private static let maps = SerialAsyncQueue(priority: .utility)

    /// Republishes the catalogue, the Spotlight index and the pinned trails'
    /// snapshots. Silent on failure, because the next launch puts it right.
    ///
    /// - Parameters:
    ///   - storageIsDurable: `false` for a launch on the in-memory fallback, whose
    ///     store holds no hikes
    ///     (``PinnedTrailPublication/liveBuild(of:in:storageIsDurable:fetch:)``).
    ///   - watch: the watch link, handed the same list.
    static func publish(
        from coordinator: HikeIntentCoordinator,
        container: ModelContainer,
        storageIsDurable: Bool,
        writer: BackgroundTrailTracker.SnapshotWriter,
        watch: WatchSessionCoordinator? = nil
    ) {
        queueLaunch(
            from: coordinator,
            to: .live(watch: watch),
            sweeping: .live(container: container, storageIsDurable: storageIsDurable, writer: writer)
        )
    }

    /// The launch's place in ``sweeps``, for a suite with writes of its own.
    static func queueLaunch(
        from coordinator: HikeIntentCoordinator,
        to consumers: LibraryConsumers,
        sweeping sweep: PinnedTrailSweep
    ) {
        sweeps.enqueue {
            await publishLibrary(from: coordinator, to: consumers)
            await publishPinnedTrails(sweep)
        }
    }

    /// Publishes the trails pinned since the launch, for an app that comes to the
    /// front.
    static func publishNewPins(
        container: ModelContainer,
        writer: BackgroundTrailTracker.SnapshotWriter
    ) {
        // `false` does for any launch: it only keeps a sweep from taking a hike for
        // gone, and this one does nothing about a hike that is.
        queueNewPins(.live(container: container, storageIsDurable: false, writer: writer))
    }

    /// A return to the front's place in ``sweeps``, for the same suite.
    static func queueNewPins(_ sweep: PinnedTrailSweep) {
        sweeps.enqueue { await publishNewPins(sweep) }
    }

    /// Reads the finished hikes once and hands the one list to every consumer.
    ///
    /// A failed read reaches none of them: an empty list would delete every entry
    /// they hold.
    ///
    /// The catalogue is stamped as the read starts. A hike sent to the watch while
    /// it ran may be missing from it, and only a catalogue read after a send may
    /// say the hike is gone (``WatchSentHikes/rows(in:)``).
    static func publishLibrary(
        from coordinator: HikeIntentCoordinator,
        to consumers: LibraryConsumers
    ) async {
        let readAt = Date.now
        let reports: [FinishedHikeReport]
        do {
            reports = try await coordinator.finishedHikes()
        } catch {
            Self.logger.debug(
                "Hike library publish failed: \(error.localizedDescription, privacy: .public)"
            )
            return
        }
        await consumers.catalog(reports, readAt)
        await consumers.spotlight(reports)
    }

    /// The catalogue on its own, for `WatchSessionCoordinator.republishLibrary()`.
    /// The Spotlight index is a launch sweep, and is left alone.
    static func publishCatalog(
        from coordinator: HikeIntentCoordinator,
        watch: WatchSessionCoordinator? = nil
    ) async {
        let live = LibraryConsumers.live(watch: watch)
        await publishLibrary(
            from: coordinator,
            to: LibraryConsumers(catalog: live.catalog, spotlight: { _ in /* no-op */ })
        )
    }

    /// - Parameter readAt: when the read of `reports` began.
    private static func saveCatalog(
        _ reports: [FinishedHikeReport],
        readAt: Date,
        watch: WatchSessionCoordinator?
    ) async {
        let catalog = Self.catalog(from: reports, writtenAt: readAt)
        SharedStore.saveHikeCatalog(catalog)
        if let watch { await watch.publish(catalog) }
    }

    /// The catalogue for `reports`, built without writing it, so that a suite can
    /// match names against the rows Siri and the pickers read.
    static func catalog(from reports: [FinishedHikeReport], writtenAt: Date = .now) -> SharedHikeCatalog {
        SharedHikeCatalog(hikes: reports.map(HikeEntity.summary(of:)), writtenAt: writtenAt)
    }

    /// A trail snapshot and a map for each hike a placed widget is pinned to, and
    /// the pruning of the rest.
    ///
    /// The selected trail is not published here for being selected, because
    /// ``BackgroundTrailTracker`` writes its file, but it is kept.
    ///
    /// Only an answer prunes. When WidgetKit cannot say what is pinned, nothing is
    /// published or deleted: a snapshot nothing draws costs a few bytes, and one
    /// deleted on a guess costs a pinned widget its trail until the app is next in
    /// front.
    ///
    /// A pinned hike the store no longer holds, deleted here or on another device,
    /// loses its files. A read that failed says nothing about the row, and keeps
    /// them. A file that came or went has the widgets asked to redraw, or a
    /// timeline would go without it, or hold the deleted route, for hours.
    static func publishPinnedTrails(_ sweep: PinnedTrailSweep) async {
        guard case .known(let pinned) = await sweep.pinnedTrails() else { return }
        let missing = pinned.filter { !sweep.hasTrailSnapshot($0) }
        var gone: Set<UUID> = []
        for hikeID in pinned {
            let files = await sweep.publishTrail(hikeID)
            if files == .discard { gone.insert(hikeID) }
        }
        // The unconfigured widgets follow the selected trail. A hike that is gone
        // is not kept for being selected: where the live feed still holds it,
        // ``publishTrail(_:writer:publication:)`` has already said to keep it.
        let kept = pinned.union(sweep.selectedHikeIDs()).subtracting(gone)
        sweep.pruneTrailSnapshots(kept)
        await sweep.pruneBasemaps(kept)
        guard !gone.isEmpty || missing.contains(where: sweep.hasTrailSnapshot) else { return }
        await sweep.reloadWidgets()
    }

    /// Writes the pinned trails that have no snapshot, and has the widgets redraw
    /// if one came of it. Where every one has its own, that costs the question to
    /// WidgetKit and a look for each file: no route is read and nothing redraws.
    ///
    /// It deletes nothing. A pin whose hike is gone is the launch's to clear.
    static func publishNewPins(_ sweep: PinnedTrailSweep) async {
        guard case .known(let pinned) = await sweep.pinnedTrails() else { return }
        let missing = pinned.filter { !sweep.hasTrailSnapshot($0) }
        for hikeID in missing { _ = await sweep.publishTrail(hikeID) }
        guard missing.contains(where: sweep.hasTrailSnapshot) else { return }
        await sweep.reloadWidgets()
    }

    /// One hike's snapshot, built as the tracker builds the selected one.
    ///
    /// - Returns: whether the trail's files may go: only for a hike the store no
    ///   longer holds, and only when the live feed does not hold it, because the
    ///   feed's next write would put them back.
    static func publishTrail(
        _ hikeID: UUID,
        writer: BackgroundTrailTracker.SnapshotWriter,
        publication: PinnedTrailPublication
    ) async -> PinnedTrailFiles {
        let snapshot: SharedTrailSnapshot
        switch await publication.build(hikeID) {
        case .snapshot(let built):
            snapshot = built
        case .gone:
            return await writer.ownsTrail(hikeID) ? .keep : .discard
        case .unavailable:
            return .keep
        }
        // No live fix: `BackgroundTrailTracker` has one for the tracked hike alone.
        // Whose file it is, is decided after the build and through the live feed's
        // writer, because a selection or a pause can arrive while the build
        // suspends.
        await writer.savePinned(snapshot)
        // Asked after the write. A deletion saves first and then clears the
        // files, so one this read misses has its clearing still to come.
        if await publication.isGone(hikeID) {
            SharedStore.clearTrailSnapshot(for: hikeID)
            return .discard
        }
        await publication.refreshBasemap(hikeID)
        return .keep
    }

    /// A pinned trail's map, framed from the polyline the widget draws: the one
    /// filed once the map's turn has come, and again where that changed under the
    /// render. An edit draws the new route's map meanwhile, and one of the old
    /// route would replace it.
    ///
    /// - Parameter render: does nothing when the map on disk already frames the
    ///   polyline.
    static func refreshFiledMap(
        of hikeID: UUID,
        render: @Sendable (UUID, [SharedTrailSnapshot.CodableCoordinate]) async -> Void
    ) async {
        var drawn: [SharedTrailSnapshot.CodableCoordinate] = []
        while let filed = SharedStore.loadTrailSnapshot(for: hikeID)?.polyline, filed != drawn {
            await render(hikeID, filed)
            drawn = filed
        }
    }

    /// One hike read into values, for each pinned trail at launch and for the
    /// trail a watch asks for (``WatchTrailPackaging/answer(to:from:fetch:)``).
    ///
    /// The context and its `Hike` stay inside this call.
    ///
    /// A watch draws the same for ``RouteRead/gone`` and ``RouteRead/failed``. The
    /// sweep does not: only a hike that is gone loses its files.
    ///
    /// - Parameter fetch: the store's fetch of one hike, which a suite can make
    ///   fail.
    @concurrent
    nonisolated static func routeInput(
        for hikeID: UUID,
        in container: ModelContainer,
        fetch: @Sendable (ModelContext, UUID) throws -> Hike? = fetchHike
    ) async -> RouteRead {
        assertOffMainThread("Reading a hike's route for a widget or a watch must stay off the main thread")
        do {
            guard let hike = try fetch(ModelContext(container), hikeID) else { return .gone }
            return .found(HikeRouteInput(hike: hike))
        } catch {
            Self.logger.debug("Hike route read failed: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }

    /// Whether the store holds no such hike. A read that fails does not say so.
    @concurrent
    nonisolated static func isGone(_ hikeID: UUID, from container: ModelContainer) async -> Bool {
        do {
            return try fetchHike(ModelContext(container), hikeID) == nil
        } catch {
            return false
        }
    }

    /// The one hike, if it still exists.
    nonisolated static func fetchHike(_ context: ModelContext, _ hikeID: UUID) throws -> Hike? {
        var descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == hikeID })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// The hikes the placed widgets are pinned to, or that WidgetKit cannot say.
    static func pinnedTrails() async -> PinnedTrails {
        #if canImport(WidgetKit)
        let configurations = try? await WidgetCenter.shared.currentConfigurations()
        guard let configurations else { return .unknown }
        return .known(Set(
            configurations.compactMap { info in
                (info.widgetConfigurationIntent(of: TrailWidgetConfiguration.self))?.hike?.id
            }
        ))
        #else
        return .known([])
        #endif
    }

    /// The selected trail, which every unconfigured widget follows.
    private static func selectedHikeIDs() -> Set<UUID> {
        guard let stored = UserDefaults.standard.string(
            forKey: SettingsKey.lastSelectedHikeID
        ), let id = UUID(uuidString: stored) else { return [] }
        return [id]
    }

    /// Where the launch's one reading of the library goes. ``live(watch:)`` is the
    /// app's: the App Group, the watch link and the system's Spotlight index, none
    /// of which a suite may touch.
    nonisolated struct LibraryConsumers: Sendable {
        /// The App Group's catalogue and the watch's copy of it, with when the read
        /// began.
        let catalog: @Sendable ([FinishedHikeReport], Date) async -> Void
        let spotlight: @Sendable ([FinishedHikeReport]) async -> Void

        static func live(watch: WatchSessionCoordinator?) -> Self {
            Self(
                catalog: { await SharedHikeCatalogPublisher.saveCatalog($0, readAt: $1, watch: watch) },
                spotlight: { await HikeSpotlightIndex.replaceEntries(with: $0) }
            )
        }
    }

    /// What ``routeInput(for:in:fetch:)`` found of one hike. A failed fetch is
    /// told from a row that is gone, as in `SelectedLine.Found`.
    nonisolated enum RouteRead: Sendable {
        /// Says nothing about the row.
        case failed
        case found(HikeRouteInput)
        /// Deleted, on this device or another.
        case gone

        /// The hike's values, or `nil` where there are none for either reason.
        var input: HikeRouteInput? {
            switch self {
            case .found(let input): input
            case .failed, .gone: nil
            }
        }
    }

    /// What the sweep does with one pinned trail's snapshot and map.
    nonisolated enum PinnedTrailFiles: Sendable, Equatable {
        /// The store holds no such hike.
        case discard
        /// Published just now, the live feed's own, or not read this time.
        case keep
    }

    /// The build and the map render, which a suite can hold open while the live
    /// writer publishes a fix or a pause.
    nonisolated struct PinnedTrailPublication: Sendable {
        nonisolated enum Build: Sendable {
            case gone
            case snapshot(SharedTrailSnapshot)
            /// A read that failed, or a route with nothing to draw. It says nothing
            /// about the files already on disk.
            case unavailable
        }

        let build: @Sendable (UUID) async -> Build
        /// Whether the hike was deleted since the build read it.
        let isGone: @Sendable (UUID) async -> Bool
        let refreshBasemap: @Sendable (UUID) async -> Void

        static func live(container: ModelContainer, storageIsDurable: Bool) -> Self {
            Self(
                build: { hikeID in
                    await liveBuild(of: hikeID, in: container, storageIsDurable: storageIsDurable)
                },
                isGone: { await SharedHikeCatalogPublisher.isGone($0, from: container) },
                refreshBasemap: { hikeID in
                    maps.enqueue {
                        await refreshFiledMap(of: hikeID) { hikeID, polyline in
                            await TrailBasemapRenderer.shared.refreshPinned(hikeID: hikeID, polyline: polyline)
                        }
                    }
                }
            )
        }

        /// The app's build. Its own function so that a suite can drive the real read
        /// with a fetch of its own.
        ///
        /// - Parameter storageIsDurable: `false` for a launch on the in-memory
        ///   fallback. Its store finds every pin gone, *successfully*, while the
        ///   hikes may be there again next launch, so that is no answer.
        static func liveBuild(
            of hikeID: UUID,
            in container: ModelContainer,
            storageIsDurable: Bool,
            fetch: @Sendable (ModelContext, UUID) throws -> Hike? = SharedHikeCatalogPublisher.fetchHike
        ) async -> Build {
            switch await SharedHikeCatalogPublisher.routeInput(for: hikeID, in: container, fetch: fetch) {
            case .found(let input):
                guard let snapshot = await BackgroundTrailTracker.buildSnapshotOffMain(from: input, liveFix: nil)
                else { return .unavailable }
                return .snapshot(snapshot)
            case .gone:
                return storageIsDurable ? .gone : .unavailable
            case .failed:
                return .unavailable
            }
        }
    }

    /// Everything the pinned-trail sweep reads and writes, because the test host
    /// gets no answer from WidgetKit and must not write to the App Group.
    nonisolated struct PinnedTrailSweep: Sendable {
        let pinnedTrails: @Sendable () async -> PinnedTrails
        let selectedHikeIDs: @Sendable () -> Set<UUID>
        /// Whether a trail has a snapshot to draw.
        let hasTrailSnapshot: @Sendable (UUID) -> Bool
        /// Writes one pinned trail's snapshot, unless the live feed owns the trail,
        /// and asks for its map. Answers whether the trail's files may go.
        let publishTrail: @Sendable (UUID) async -> PinnedTrailFiles
        /// Deletes every per-hike snapshot but these.
        let pruneTrailSnapshots: @Sendable (Set<UUID>) -> Void
        /// Deletes every trail's map but these.
        let pruneBasemaps: @Sendable (Set<UUID>) async -> Void
        /// Redraws the widgets, unless a live recording owns them
        /// (`TrailWidgetReload`).
        let reloadWidgets: @Sendable () async -> Void

        static func live(
            container: ModelContainer,
            storageIsDurable: Bool,
            writer: BackgroundTrailTracker.SnapshotWriter
        ) -> Self {
            Self(
                pinnedTrails: SharedHikeCatalogPublisher.pinnedTrails,
                selectedHikeIDs: SharedHikeCatalogPublisher.selectedHikeIDs,
                hasTrailSnapshot: { SharedStore.hasTrailSnapshot(for: $0) },
                publishTrail: { hikeID in
                    await SharedHikeCatalogPublisher.publishTrail(
                        hikeID,
                        writer: writer,
                        publication: .live(container: container, storageIsDurable: storageIsDurable)
                    )
                },
                pruneTrailSnapshots: { SharedStore.pruneTrailSnapshots(keeping: $0) },
                pruneBasemaps: { await TrailBasemapRenderer.shared.prune(keeping: $0) },
                reloadWidgets: { await writer.reloadWidget() }
            )
        }
    }
}
