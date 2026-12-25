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
    /// Prefetching during the walk names only regions a fix arrived in, so the
    /// stretches that lost their fixes, which most need a mapped route, are
    /// the ones nobody asked for. So Stop asks for them, and again for the
    /// regions either side, whose fixes often arrived with no signal: see
    /// ``TrailGraphCorridor/coordinates(bridging:)``.
    ///
    /// Nothing is downloaded for a recording without gaps, and the download is
    /// abandoned after ``gapGraphDownloadBudget``. A stretch whose region did
    /// not come keeps its GPS line.
    ///
    /// A region a downloaded area holds is read first, with or without a
    /// connection, and spends neither the cap nor the budget: see
    /// ``downloadedTrailGraph(corridor:provider:)``. A walk ending in a
    /// downloaded valley is the likeliest to be stopped with no signal.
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
        // The cache is asked for the rest alone, because the copy it keeps of
        // a region can be from before the download came
        // (``TrailGraphSquareLibrary/downloadSupersedes(_:readOver:)``).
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
                "Cached trail graph could not be loaded: \(error.publicLogText, privacy: .public)"
            )
        }
        guard !downloaded.graphs.isEmpty else { return graph }
        let cached = graph.map { [$0] } ?? []
        return await Self.trailGraphOffMain(merging: cached + downloaded.graphs)
    }

    /// `graphs` as one graph, the last one's copy where several hold an id
    /// (``TrailGraph/init(merging:)``), off the main actor: there can be
    /// ``TrailGraphProviding/maximumAssembledRegions`` of them, and Stop's
    /// progress is on screen.
    @concurrent
    nonisolated private static func trailGraphOffMain(merging graphs: [TrailGraph]) async -> TrailGraph {
        assertOffMainThread("A recording's trail graph must be merged off the main thread")
        return TrailGraph(merging: graphs)
    }

    /// The graph of each region of `corridor` a downloaded area holds, for the
    /// caller to merge once; which regions those were; and a point in each of
    /// the others, in the corridor's order, for
    /// ``downloadTrailGraph(corridor:provider:)``.
    ///
    /// Asks no network policy, because it makes no request, and keeps nothing
    /// in the provider's cache. Bounded by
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
        // The budget covers the whole run, so that several slow regions still
        // fit and one on a dead connection cannot hold the Stop open.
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
        // Where no name was shown (Siri, the watch, a recovered walk),
        // measured against the prepared distance and shape, which are the last
        // word on the walk: see
        // ``HikeRecorder/stop(customName:offeredTitle:)``.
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
            title: suggestedTitle ?? Self.defaultTitle(for: prepared.startedAt),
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
            throw .save(error.publicLogText)
        }
    }

    /// Files the workout the hike owes Health, if the hiker asked for that,
    /// for the save that keeps the hike to commit with it.
    ///
    /// Staged in the hike's own save, never one after it: a process ended
    /// between the two would leave a saved hike owing nothing. Each caller
    /// takes it back if that save is refused
    /// (``HikeWorkoutExport/FirstWrite/rollBack(in:)``). See *Owed until it
    /// lands* in `HikeWorkoutExport.swift`.
    ///
    /// The ascent and descent come off the accumulator, where they are fused
    /// with the barometer. The pauses come off the saved line and not the
    /// journal's list: see ``HikeWorkoutPauses``. The weather is kept only if
    /// it is about this walk: see ``HikeWorkoutWeather``.
    ///
    /// Nothing on temporary storage: the launch that saves the walk for good
    /// writes it, and a second workout would be a second walk in Health.
    private func oweHealth(
        _ hikeID: UUID,
        session: TrackJournalSession,
        prepared: PreparedRecording
    ) -> HikeWorkoutExport.FirstWrite? {
        guard storageIsDurable, workoutWriter != nil, HikeWorkoutExport.isEnabled(in: defaults) else { return nil }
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

    /// Writes the hike to Health, only after the save has landed: Health must
    /// never hold a walk this app does not.
    ///
    /// Nobody waits for it, and a write that fails can still leave something
    /// in Health, which cannot be read or swept. So
    /// ``HikeWorkoutExport/write(_:with:filingInto:)`` marks the hike before
    /// Health hears anything, and the hike's deletion takes back whatever was
    /// left.
    private func exportToHealth(_ firstWrite: HikeWorkoutExport.FirstWrite?) {
        guard let firstWrite, let workoutWriter else { return }
        let request = firstWrite.request
        let filing = firstWrite.filing
        workoutQueue.enqueue(for: request.hikeID) { [container] in
            await HikeWorkoutExport.export(request, owing: filing, with: workoutWriter, filingInto: container)
        }
    }

    /// Finishes the draft this recording has been writing into, in the one
    /// commit that also writes the walk it was and the workout it owes Health.
    ///
    /// Every field it touches is read first, because a refused save has to
    /// leave a draft that is still recordable: a half-finalized one is a hike
    /// the recorder no longer owns and the hiker cannot finish.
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
        // Replaced at the save and never during the walk: the draft is a
        // mirrored row and the Live Activity's title, so each change would be
        // an upload and a Lock Screen renaming itself. Into `title`, never
        // `customName`, which is what the hiker typed.
        if let suggestedTitle { existing.title = suggestedTitle }
        existing.isRecording = false
        // In the same commit as the hike: see ``RecordedWalk``.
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
            throw .save(error.publicLogText)
        }
    }

    /// What a recording keeps beside its line: the stretches trail matching
    /// left a question on, and the ends that were not walked. `nil` for a walk
    /// with neither.
    private static func routeEdit(of prepared: PreparedRecording) -> RouteEdit? {
        let edit = RouteEdit(assembly: prepared.assembly, notOnFoot: prepared.notOnFoot)
        return edit.isEmpty ? nil : edit
    }

    /// Saves a stopped recording at once, each stretch trail matching left a
    /// question on at its default, with the questions kept on the hike: see
    /// ``RouteAssembly``. So Stop finishes wherever it is pressed.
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
            throw .save(error.publicLogText)
        }
    }

    func finishSavedSession(
        _ session: TrackJournalSession,
        journal: TrackJournal
    ) async {
        // Before anything here suspends: once `resetSession()` lets go of the
        // draft, nothing else stops a fix from starting a walk on it.
        recordingDidSave?(session.metadata.sessionID)
        // And before the hike, already in the list, can be deleted: see
        // ``discardKeptWalk(ofDeletedHike:)``.
        if !storageIsDurable { keptForNextLaunch = session.metadata.sessionID }
        endRecordingActivity(.finished)
        await clearSharedRecordingState(
            sessionID: session.metadata.sessionID
        )
        do {
            if storageIsDurable {
                try await journal.discard()
            } else if let title = try existingHike(sessionID: session.metadata.sessionID)?.title {
                try await journal.keepTitle(title)
            }
        } catch {
            Self.logger.error(
                """
                Saved hike but could not settle its finished journal: \
                \(error.localizedDescription, privacy: .public)
                """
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
        if let diagnostic = failure.diagnostic {
            Self.logger.error("The recording failed: \(diagnostic, privacy: .public)")
        }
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
        // the walk for a retry: see ``unclaimedSeed``.
        if sessionID == nil, let carriedSeed { unclaimedSeed = carriedSeed }
        phase = .failed(failure)
        startRequested = false
        if sessionID != nil {
            publishSharedRecordingSnapshot(force: true)
        }
        // No failure but a refused resume's leaves a panel up
        // (`HikeRecorder.refuseResume(_:)`). `endLocationUpdates: false` means
        // the sensors are already off or never started, not that the recording
        // carries on, and nothing publishes again, so a panel left here would
        // go on saying *Paused*.
        //
        // `.abandoned` even where `canRetrySave` is true: no `Hike` stands
        // behind those figures yet, and a lingering final panel claims one.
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

    /// Lets go of everything a recording session owns, so that the next begins
    /// with none of the last one's. The one list of it, for both
    /// ``resetSession()`` and ``initializeSessionState(id:startedAt:)``: a new
    /// field is cleared here alone.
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
        journalWriteFailure = nil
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
        // town and the trail would be: see ``RecordingTitle``.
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
        startRequested = false
        sessionStartedAt = startedAt
        sessionsBegun += 1
        fixWindow = RecordingFixWindow(opensAt: startedAt)
        sessionUptimeBase = uptime()
        startElevationUpdates()
        startMotionUpdates()
        source.startRecordingUpdates(profile: resolvedEnergyProfile())
        phase = .waitingForFix
        publishSharedRecordingSnapshot(force: true)
    }

    /// The name the hiker typed into the Stop alert, as it should be stored:
    /// bounded by ``HikeTitle/bounded(_:)``, as a rename is.
    nonisolated static func normalizedCustomName(
        _ customName: String?
    ) -> String? {
        HikeTitle.bounded(customName)
    }
}
