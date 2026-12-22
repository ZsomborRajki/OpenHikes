//
//  HikeRecorder+Persistence.swift
//  OpenHikes
//
//  Persistence, session lifecycle, and failure/reset helpers for
//  HikeRecorder, split out to keep HikeRecorder+Helpers.swift under the
//  file-length limit.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData

// MARK: - Save Preparation & Persistence

extension HikeRecorder {

    // MARK: Save preparation

    /// Everything the save writes, worked out off the main actor — see
    /// ``RecordingPreparation/forSave(points:startedAt:graph:gapDistances:)``.
    func prepareForSave(
        _ session: TrackJournalSession
    ) async throws(RecordingFailure) -> PreparedRecording {
        guard session.metadata.endedAt != nil else { throw .save(String(
            localized: "The recording has not been finished yet."
        )) }

        let (normalized, graph, gapEvidence) = await normalizeSession(session)
        // `forSave` is typed `throws(RecordingFailure)` and `@concurrent`
        // preserves that, so the failure propagates as itself — no re-catch,
        // no `localizedDescription` round-trip through `any Error`.
        let prepared = try await RecordingPreparation.forSave(
            points: normalized,
            startedAt: session.metadata.startedAt,
            graph: graph,
            gapDistances: gapEvidence
        )
        Self.logger.debug(
            """
            Prepared recording: points=\(normalized.count, privacy: .public) \
            graph=\(graph != nil, privacy: .public) \
            matched=\(prepared.matchResult != nil, privacy: .public) \
            checks=\(prepared.assembly?.checks.count ?? 0, privacy: .public)
            """
        )
        return prepared
    }

    func normalizeSession(
        _ session: TrackJournalSession
    ) async -> (        normalized: [RecordingPoint],
        graph: TrailGraph?,
        gapEvidence: [Int: Double]
    ) {
        let normalized = await RecordingPreparation
            .normalizedPointsOffMain(session.points)
        let graph = await trailGraph(covering: normalized)
        let gapEvidence = await gapDistances(for: normalized)
        return (normalized, graph, gapEvidence)
    }

    /// The trail graph this recording is matched against.
    ///
    /// A finished recording is the one moment where reaching the network for a
    /// graph earns its cost. Prefetching during the walk can only name regions
    /// a fix arrived in, so the stretches that lost their fixes — the ones
    /// that most need a mapped route to be reconstructed from — are precisely
    /// the ones no region was ever requested for. Left at the cached graph,
    /// the matcher arrives at the gap with nothing to route through and draws
    /// a straight line. The fixes either side of such a stretch are often
    /// the ones that arrived with no signal, so their regions are asked for
    /// again, after the ones between — see
    /// ``TrailGraphCorridor/coordinates(bridging:)``.
    ///
    /// Bounded on both sides: nothing is downloaded for a recording without
    /// gaps, and the download as a whole is abandoned after
    /// ``gapGraphDownloadBudget`` so a stop on a dead connection isn't held
    /// open by per-region timeouts. Whatever landed inside the budget is used
    /// and the rest of the route keeps its GPS geometry, which is the same
    /// partial answer this pipeline gives everywhere else.
    ///
    /// A region a downloaded area holds is no download: it is read off the
    /// device first, with or without a connection, and spends neither the
    /// cap nor the budget, which are left to the regions that need a request
    /// — see ``downloadedTrailGraph(corridor:provider:)``. A stretch lost in
    /// a valley the hiker downloaded is the likeliest to be stopped with no
    /// signal, and with none the network policy refuses every request.
    private func trailGraph(
        covering points: [RecordingPoint]
    ) async -> TrailGraph? {
        guard let trailGraphProvider else { return nil }
        let corridor = TrailGraphCorridor.coordinates(bridging: points)
        let downloaded = await downloadedTrailGraph(
            corridor: corridor,
            provider: trailGraphProvider
        )
        if !downloaded.unheld.isEmpty {
            await downloadTrailGraph(
                corridor: downloaded.unheld,
                provider: trailGraphProvider
            )
        }
        // A region read out of a download is the download's, never a copy the
        // provider kept from before it came (``TrailGraphSquareLibrary/downloadSupersedes(_:readOver:)``),
        // so the cache is asked for the rest alone, and the two merge on
        // OpenStreetMap's node ids.
        let covering = points.map(\.coordinate) + corridor
        let elsewhere = downloaded.regions.isEmpty ? covering : covering.filter { coordinate in
            trailGraphProvider.region(containing: coordinate)
                .map { !downloaded.regions.contains($0) } ?? true
        }
        var graph: TrailGraph?
        do {
            graph = try await trailGraphProvider.cachedGraph(covering: elsewhere)
        } catch {
            Self.logger.error(
                "Cached trail graph could not be loaded: \(error.localizedDescription, privacy: .public)"
            )
        }
        guard !downloaded.graphs.isEmpty else { return graph }
        let cached = graph.map { [$0] } ?? []
        return await Self.trailGraphOffMain(merging: cached + downloaded.graphs)
    }

    /// `graphs` as one graph, the last one's copy where several hold an id
    /// (``TrailGraph/init(merging:)``), without occupying the main actor:
    /// there can be ``TrailGraphProviding/maximumAssembledRegions`` of them,
    /// and Stop's progress is on screen. `@concurrent` as
    /// ``RecordingPreparation/normalizedPointsOffMain(_:)`` is, so the work
    /// stays in the caller's task.
    @concurrent
    nonisolated private static func trailGraphOffMain(merging graphs: [TrailGraph]) async -> TrailGraph {
        assertOffMainThread("A recording's trail graph must be merged off the main thread")
        return TrailGraph(merging: graphs)
    }

    /// The graph of each region of `corridor` a downloaded area holds, read
    /// off the device, for the caller to merge once and off the main actor
    /// (``trailGraphOffMain(merging:)``); which regions those were; and a
    /// point in each of the others, in the corridor's order, for
    /// ``downloadTrailGraph(corridor:provider:)`` to ask the network about.
    ///
    /// Asks no network policy, because it makes no request
    /// (``TrailGraphProviding/downloadedGraph(around:)``), and keeps nothing
    /// in the provider's cache, as a route's regions past the network's
    /// budget are not kept (``TrailGraphProviding/assembledGraph(covering:)``).
    /// Bounded as those are, by
    /// ``TrailGraphProviding/maximumAssembledRegions``, because every region
    /// read is held in memory at once.
    private func downloadedTrailGraph(
        corridor: [CLLocationCoordinate2D],
        provider: some TrailGraphProviding
    ) async -> (
        graphs: [TrailGraph],
        regions: Set<TrailGraphRegion>,
        unheld: [CLLocationCoordinate2D]
    ) {
        var graphs: [TrailGraph] = []
        var regions: Set<TrailGraphRegion> = []
        var unheld: [CLLocationCoordinate2D] = []
        let firsts = provider.firstCoordinatePerRegion(
            in: corridor,
            limit: type(of: provider).maximumAssembledRegions
        )
        for coordinate in firsts {
            guard !Task.isCancelled else { break }
            guard let region = provider.region(containing: coordinate),
                  let held = await provider.downloadedGraph(around: coordinate) else {
                unheld.append(coordinate)
                continue
            }
            graphs.append(held)
            regions.insert(region)
        }
        return (graphs, regions, unheld)
    }

    private func downloadTrailGraph(
        corridor: [CLLocationCoordinate2D],
        provider: any TrailGraphProviding
    ) async {
        guard trailGraphNetworkDecision(.interactive).isAllowed else { return }
        let coordinates = provider.firstCoordinatePerRegion(
            in: corridor,
            limit: TrailGraphCorridor.maximumGapRegions
        )
        guard !coordinates.isEmpty else { return }
        Self.logger.debug(
            "Downloading \(coordinates.count, privacy: .public) trail graph region(s) to close recording gaps"
        )
        let budget = Self.gapGraphDownloadBudget
        // A race rather than a per-request timeout: the budget covers the
        // whole run, so eight regions that each take three seconds still fit
        // while one region on a dead connection cannot consume it alone.
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                try? await Task.sleep(for: budget)
            }
            group.addTask {
                for coordinate in coordinates {
                    guard !Task.isCancelled else { return }
                    try? await provider.prefetch(around: coordinate)
                }
            }
            await group.next()
            group.cancelAll()
        }
    }

    // MARK: Persistence

    func persist(
        _ session: TrackJournalSession,
        prepared: PreparedRecording,
        customName: String? = nil
    ) throws(RecordingFailure) -> Hike {
        let hikeID = session.metadata.sessionID
        stats.dominantTrailName = prepared.matchedTrailName
        // The name the stop alert showed, when the hiker was shown one — see
        // ``HikeRecorder/stop(customName:offeredTitle:)``. Otherwise — Siri,
        // the watch, a recovered walk — measured against the prepared distance
        // rather than the live one: this is the last word on how long the
        // walk was, and the share the floor is applied to should be a share
        // of it. Its shape is the prepared route's for the same reason, read
        // off the main thread when it was prepared.
        let suggestedTitle = offeredTitle ?? suggestedTitle(
            forDistance: prepared.distanceMeters,
            shape: prepared.shape,
            startedAt: prepared.startedAt
        )
        if let existing = try existingHike(sessionID: hikeID) {
            guard existing.isRecording else { return existing }
            return try finalizeDraft(
                existing,
                session: session,
                prepared: prepared,
                customName: customName,
                suggestedTitle: suggestedTitle
            )
        }

        let hike = Hike(
            title: session.metadata.title
                ?? suggestedTitle
                ?? Self.defaultTitle(for: prepared.startedAt),
            distanceMeters: prepared.distanceMeters,
            id: hikeID,
            date: prepared.startedAt,
            tintHex: Hike.randomTintHex(),
            route: prepared.route,
            rawRoute: prepared.rawRoute,
            isRecording: false
        )
        hike.customName = customName
        hike.routeEdit = Self.routeEdit(of: prepared)
        container.mainContext.insert(hike)
        let walk = insertRecordedWalk(
            for: hike,
            session: session,
            prepared: prepared
        )
        let firstWrite = oweHealth(hikeID, session: session, prepared: prepared)
        do {
            try saveModelContext(container.mainContext)
            exportToHealth(firstWrite)
            return hike
        } catch {
            firstWrite?.rollBack(in: container.mainContext)
            discardRecordedWalk(walk)
            container.mainContext.delete(hike)
            throw .save(error.localizedDescription)
        }
    }

    /// Files the workout the hike owes Health, if the hiker asked for that,
    /// for the save that keeps the hike to commit with it.
    ///
    /// **Owed before it is asked for** (#1990), so a write Health could not
    /// take, or one this process never finished, is made again at the next
    /// return to the foreground — see *Owed until it lands* in
    /// `HikeWorkoutExport.swift`. Staged in the hike's own save, never one
    /// after it: a process ended between the two would leave a saved hike
    /// owing nothing, which the next launch's recovery does not write
    /// either. Each caller takes it back with the hike if that save is
    /// refused (``HikeWorkoutExport/FirstWrite/rollBack(in:)``).
    ///
    /// The ascent and descent come off the accumulator rather than from the
    /// saved line: they are barometrically fused where the device had a
    /// barometer, and re-deriving them from route altitudes would be a second
    /// opinion that could only disagree with the figures the hike itself
    /// shows. The weather is read here, at save, and only kept if it is
    /// about this walk — see ``HikeWorkoutWeather``.
    ///
    /// The workout ends when the hiker pressed Stop, and its pauses come off
    /// the saved line — see ``HikeWorkoutPauses`` for why not off the
    /// journal's own pause list.
    private func oweHealth(
        _ hikeID: UUID,
        session: TrackJournalSession,
        prepared: PreparedRecording
    ) -> HikeWorkoutExport.FirstWrite? {
        guard workoutWriter != nil, HikeWorkoutExport.isEnabled(in: defaults) else { return nil }
        let endedAt = HikeWorkoutPauses.end(
            stoppedAt: session.metadata.endedAt,
            startedAt: prepared.startedAt,
            route: prepared.route
        )
        let request = HikeWorkoutRequest(
            hikeID: hikeID,
            startedAt: prepared.startedAt,
            endedAt: endedAt,
            pauses: HikeWorkoutPauses.pauses(in: prepared.route, from: prepared.startedAt, to: endedAt),
            distanceMeters: prepared.distanceMeters,
            elevationGainMeters: accumulator.elevationGainMeters,
            elevationLossMeters: accumulator.elevationLossMeters,
            weather: HikeWorkoutWeather(
                state: weatherState(),
                walkFrom: prepared.startedAt,
                to: endedAt
            ),
            route: prepared.route
        )
        return HikeWorkoutExport.FirstWrite(staging: request, in: container.mainContext)
    }

    /// Writes the hike to Health, once the save that filed what it owes
    /// Health has landed.
    ///
    /// **After** the save, and only after a successful one: Health is a second
    /// store and it must never hold a walk this app does not. Fire-and-forget
    /// because the hiker is waiting for their hike to appear and a Health
    /// round trip is not something to make them wait on — and because there is
    /// nothing to report. A failed write can still leave something in Health,
    /// and unlike a file written outside SwiftData nothing can sweep for it,
    /// because Health cannot be read. So its owner is filed first:
    /// ``HikeWorkoutExport/write(_:with:filingInto:)`` marks the hike before
    /// Health hears anything, and the hike's deletion takes back whatever the
    /// write left, by the hike's own identifier.
    private func exportToHealth(_ firstWrite: HikeWorkoutExport.FirstWrite?) {
        guard let firstWrite, let workoutWriter else { return }
        let request = firstWrite.request
        let filing = firstWrite.filing
        workoutQueue.enqueue(for: request.hikeID) { [container] in
            await HikeWorkoutExport.export(request, owing: filing, with: workoutWriter, filingInto: container)
        }
    }

    /// Finishes the draft this recording has been writing into, in the one
    /// commit that also writes the walk it was and the workout it owes
    /// Health.
    ///
    /// Every field it touches is read back first, because a refused save has
    /// to leave a draft that is still recordable — see the rollback below and
    /// ``aRefusedSaveLeavesNoWalk``. A half-finalized draft is worse than a
    /// failed save: it is a hike the recorder no longer owns and the hiker
    /// cannot finish.
    private func finalizeDraft(
        _ existing: Hike,
        session: TrackJournalSession,
        prepared: PreparedRecording,
        customName: String?,
        suggestedTitle: String?
    ) throws(RecordingFailure) -> Hike {
        let previousDistance = existing.distanceMeters
        let previousDate = existing.date
        let previousRoute = existing.route
        let previousRawRoute = existing.rawRoute
        let previousCustomName = existing.customName
        let previousTitle = existing.title
        let previousEdit = existing.routeEditData

        existing.distanceMeters = prepared.distanceMeters
        existing.date = prepared.startedAt
        existing.replaceRoute(with: prepared.route)
        existing.rawRoute = prepared.rawRoute
        existing.routeEdit = Self.routeEdit(of: prepared)
        existing.customName = customName
        // The draft was named for the time of day before the first fix
        // arrived, because that was all there was to go on. Replaced here
        // rather than while the walk was running: the draft is a mirrored row
        // and it is what the Live Activity draws, so a name that changed
        // every time one trail overtook another would be a CloudKit export
        // per flip and a Lock Screen renaming itself under the hiker.
        //
        // Into `title` and never `customName`. `customName` is the name a
        // person typed and `displayTitle` prefers it, so a hiker who typed
        // one in the stop alert keeps it — what is replaced here is only ever
        // a default this app chose for them.
        if let suggestedTitle { existing.title = suggestedTitle }
        existing.isRecording = false
        // The walk this recording was, in the same commit as the hike it
        // finalizes — see ``RecordedWalk``.
        let walk = insertRecordedWalk(
            for: existing,
            session: session,
            prepared: prepared
        )
        let firstWrite = oweHealth(existing.id, session: session, prepared: prepared)
        do {
            try saveModelContext(container.mainContext)
            exportToHealth(firstWrite)
            return existing
        } catch {
            firstWrite?.rollBack(in: container.mainContext)
            discardRecordedWalk(walk)
            existing.distanceMeters = previousDistance
            existing.date = previousDate
            existing.replaceRoute(with: previousRoute)
            existing.rawRoute = previousRawRoute
            existing.routeEditData = previousEdit
            existing.customName = previousCustomName
            existing.title = previousTitle
            existing.isRecording = true
            throw .save(error.localizedDescription)
        }
    }

    /// What a recording keeps about its line beside the line: the stretches
    /// trail matching left a question on, and the ends that were not walked.
    /// `nil` for a walk with neither, which keeps no column.
    private static func routeEdit(of prepared: PreparedRecording) -> RouteEdit? {
        let edit = RouteEdit(assembly: prepared.assembly, notOnFoot: prepared.notOnFoot)
        return edit.isEmpty ? nil : edit
    }

    /// Saves a stopped recording, at once.
    ///
    /// A recording trail matching had moved, bridged or found ambiguous used
    /// to stop here in a review, and was a hike only once the hiker had
    /// answered for every such stretch. It is saved now with each stretch at
    /// its default and the questions kept on the hike — see
    /// ``RouteAssembly`` — so Stop finishes wherever it is pressed: on a
    /// screen, by Siri, from the watch.
    func finishPreparedSession(
        _ session: TrackJournalSession,
        journal: TrackJournal,
        customName: String? = nil
    ) async throws(RecordingFailure) -> Hike {
        if let existing = try existingHike(
            sessionID: session.metadata.sessionID
        ), !existing.isRecording {
            await finishSavedSession(session, journal: journal)
            return existing
        }

        let pending = PendingPreparedSave(
            session: session,
            prepared: try await prepareForSave(session),
            customName: customName
        )
        pendingPreparedSave = pending
        let hike = try persist(
            session,
            prepared: pending.prepared,
            customName: pending.customName
        )
        await finishSavedSession(session, journal: journal)
        return hike
    }

    func existingHike(sessionID: UUID) throws(RecordingFailure) -> Hike? {
        let descriptor = FetchDescriptor<Hike>(
            predicate: #Predicate { $0.id == sessionID }
        )
        do {
            return try container.mainContext.fetch(descriptor).first
        } catch {
            throw .save(error.localizedDescription)
        }
    }

    func finishSavedSession(
        _ session: TrackJournalSession,
        journal: TrackJournal
    ) async {
        // First, before anything here suspends: once `resetSession()` lets go
        // of the draft, nothing else stops a fix from starting a walk on it.
        recordingDidSave?(session.metadata.sessionID)
        endRecordingActivity(.finished)
        await clearSharedRecordingState(
            sessionID: session.metadata.sessionID
        )
        do {
            try await journal.discard()
        } catch {
            Self.logger.error(
                "Saved hike but could not remove its finished journal: \(error.localizedDescription, privacy: .public)"
            )
        }
        resetSession()
    }

    // MARK: Failure / reset

    func fail(
        _ failure: RecordingFailure,
        endLocationUpdates: Bool = true,
        endsActivity: Bool = true
    ) {
        cancelLiveMatching(clearWindow: false)
        cancelTrailGraphPrefetches()
        resetAutoPause()
        if endLocationUpdates {
            stopLocationSensors()
        }
        journalFlushTask?.cancel()
        journalFlushTask = nil
        failureIsRefusedResume = false
        // A handoff whose start failed before a session took its walk keeps
        // the walk for a retry — see ``unclaimedSeed``.
        if sessionID == nil, let carriedSeed { unclaimedSeed = carriedSeed }
        phase = .failed(failure)
        startRequested = false
        if sessionID != nil {
            publishSharedRecordingSnapshot(force: true)
        }
        // From every one of its call sites but a refused resume's — see
        // `HikeRecorder.refuseResume(_:)` — because no failure leaves a
        // recording still taking fixes. The flag
        // `endLocationUpdates: false` does not mean "it carries on" — it means
        // the sensors are already off or were never started: `stop()` and
        // `discard()` stop them first, and the activation and recovery paths
        // fail before `initializeSessionState(id:startedAt:)` starts them. So
        // the last state the panel holds says `isCapturingFixes: false`, which
        // it draws as *Paused*, and nothing publishes again to correct it: the
        // panel goes on saying the walk is waiting for the hiker until the
        // system's stale date makes it merely look old, and then goes on
        // saying it.
        //
        // `.abandoned` rather than `.finished` even where `canRetrySave` is
        // true: no `Hike` stands behind those figures yet, and a lingering
        // final panel claims one that was saved. A hiker who retries and
        // succeeds is looking at the app, not at the Lock Screen. Harmless
        // where no recording panel is up — `endRecordingActivity(_:)` checks —
        // so a followed trail's activity is left where it is.
        if endsActivity { endRecordingActivity(.abandoned) }
    }

    /// Ends whatever session there is, and every request waiting to make or
    /// resume one, and leaves the recorder idle.
    func resetSession() {
        clearSessionScopedState()
        phase = .idle
        sessionStartedAt = nil
        fixWindow = nil
        currentHike = nil
        sessionID = nil
        sessionUptimeBase = nil
        startRequested = false
        activationID = nil
        resumeID = nil
        carriedSeed = nil
    }

    /// Lets go of everything a recording session owns, so the next session
    /// begins with none of the last one's: its figures and trace, its fixes,
    /// its live matching, the trail names, start place and title it would
    /// offer, its tasks and its widget throttle.
    ///
    /// The one list of it, for both ``resetSession()`` and
    /// ``initializeSessionState(id:startedAt:)``, so a start that some day
    /// skipped the reset would still not carry the last walk's names into the
    /// next, and a new field is cleared by adding it here alone (#1757). Each
    /// of the two keeps only what is its own: the phase, the sensors, the
    /// session's ids and the requests waiting on one.
    func clearSessionScopedState() {
        cancelTrailGraphPrefetches()
        recoveryState = .absent
        pendingPreparedSave = nil
        lastAcceptedPoint = nil
        recentFixes.removeAll()
        accumulator = RecordingDistanceAccumulator()
        elevationFilter.reset()
        latestMotionState = .unknown
        resetAutoPause()
        autoPause.refresh?.cancel()
        autoPause.refresh = nil
        resumeMark = RecordingResumeMark()
        acceptedFixRevision = 0
        cancelLiveMatching(clearWindow: true)
        trailNames = RecordingTrailNames()
        startPlaceName = nil
        hasAskedForStartPlace = false
        offeredTitle = nil
        journalFlushTask?.cancel()
        journalFlushTask = nil
        pendingFixMergeTask?.cancel()
        pendingFixMergeTask = nil
        lastSharedSnapshotAt = nil
        lastSharedSnapshotPointCount = 0
        stats.reset()
        trace.reset()
    }

    // MARK: Default titles

    nonisolated private static let afternoonEndHour = 17
    nonisolated private static let eveningEndHour = 22

    nonisolated static func defaultTitle(
        for date: Date,
        calendar: Calendar = .current
    ) -> String {
        let timeOfDay: String
        switch calendar.component(.hour, from: date) {
        case 5..<12: timeOfDay = String(localized: "Morning Hike")
        case 12..<Self.afternoonEndHour: timeOfDay = String(localized: "Afternoon Hike")
        case Self.afternoonEndHour..<Self.eveningEndHour: timeOfDay = String(localized: "Evening Hike")
        default: timeOfDay = String(localized: "Hike")
        }
        // The shape every offered name has, with the time of day where the
        // town and the trail would be — see ``RecordingTitle``.
        return timeOfDay + RecordingTitle.separator + RecordingTitle.day(date, calendar: calendar)
    }

    // MARK: Session lifecycle helpers

    func cleanUpMissingSession() async {
        do {
            try deleteOrphanedRecordingHikes()
        } catch {
            fail(error, endLocationUpdates: false)
            return
        }
        endRecordingActivity(.abandoned)
        await clearSharedRecordingState(sessionID: nil)
        phase = .idle
    }

    func initializeSessionState(id: UUID, startedAt: Date) {
        clearSessionScopedState()
        unclaimedSeed = nil
        sessionID = id
        sessionStartedAt = startedAt
        fixWindow = RecordingFixWindow(opensAt: startedAt)
        sessionUptimeBase = uptime()
        startElevationUpdates()
        startMotionUpdates()
        source.startRecordingUpdates(profile: resolvedEnergyProfile())
        phase = .waitingForFix
        publishSharedRecordingSnapshot(force: true)
    }

    /// The name the hiker typed into the Stop alert, as it should be stored.
    ///
    /// Its own name rather than a bare ``HikeTitle/bounded(_:)`` call because
    /// this is the recorder's vocabulary and `RecordingView` reasons about it
    /// by that name — but the rule itself lives in one place, so the alert's
    /// field and the rename field cannot drift apart.
    nonisolated static func normalizedCustomName(
        _ customName: String?
    ) -> String? {
        HikeTitle.bounded(customName)
    }
}
