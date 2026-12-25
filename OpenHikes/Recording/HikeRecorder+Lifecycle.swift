//
//  HikeRecorder+Lifecycle.swift
//  OpenHikes
//
//  Session lifecycle methods for HikeRecorder, split out to keep companion
//  files under the file-length limit.
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData

// MARK: - Session Lifecycle

extension HikeRecorder {
    func recoverOpenSession(automaticallyResume: Bool = true) async {
        guard phase == .idle || phase == .recovering else { return }
        guard let journal else {
            phase = .idle
            return
        }
        phase = .recovering
        let loadedSession: TrackJournalSession?
        do {
            loadedSession = try await journal.loadSession()
        } catch {
            holdUnreadableJournal(error)
            return
        }
        guard let loadedSession else {
            await cleanUpMissingSession()
            return
        }
        var session = loadedSession
        let (recoveredHike, recoveryLastUpdatedAt): (Hike, Date)
        do {
            (recoveredHike, recoveryLastUpdatedAt) = try prepareRecoveredSession(from: session)
        } catch {
            holdUnreadableJournal(error)
            return
        }
        if !recoveredHike.isRecording {
            phase = .saving
            await finishSavedSession(session, journal: journal)
            return
        }
        do {
            try await journal.reopenForAppending()
            try await mergeWidgetFixesAndReloadSession(&session, journal: journal)
        } catch {
            holdUnreadableJournal(error)
            return
        }
        let recoveredPoints = session.points
        session.points = await RecordingPreparation
            .normalizedPointsOffMain(recoveredPoints)
        lastAcceptedPoint = session.points.last
        rebuildLiveState(from: session.points)
        await finishRecovery(
            session: session,
            journal: journal,
            recoveryLastUpdatedAt: recoveryLastUpdatedAt,
            automaticallyResume: automaticallyResume
        )
    }

    func finishRecovery(
        session: TrackJournalSession,
        journal: TrackJournal,
        recoveryLastUpdatedAt: Date,
        automaticallyResume: Bool
    ) async {
        // The launch that asked for the town took the answer with it, so it is
        // asked again about the same first point. A finished walk is saved
        // here, often before the answer is back, and is then named without
        // one.
        nameStartPlace(at: session.points.first?.coordinate)
        if session.metadata.endedAt != nil {
            phase = .saving
            // Its graph is read once, and this can run ahead of the downloaded
            // areas' opening: see ``downloadsOpened``.
            await downloadsOpened?()
            // What Stop was told, by the launch that did not get to save it.
            offeredTitle = session.metadata.offeredTitle
            do {
                _ = try await finishPreparedSession(
                    session,
                    journal: journal,
                    customName: session.metadata.customName
                )
            } catch {
                fail(error, endLocationUpdates: false)
            }
            return
        }
        let summary = RecordingRecoverySummary(
            startedAt: session.metadata.startedAt,
            lastUpdatedAt: recoveryLastUpdatedAt,
            distanceMeters: stats.distanceMeters,
            pointCount: stats.pointCount
        )
        let wasPaused = session.metadata.pausedIntervals.last.map { interval in
            interval.endedAt == nil
        } ?? false
        if wasPaused {
            phase = .paused
            recoveryState = .needsDecision(summary)
            source.releaseOrphanedBackgroundActivity()
            rearmPausedMovementWatch(at: session.points.last?.coordinate)
            publishSharedRecordingSnapshot(force: true)
            return
        }
        let isRecent = clock().timeIntervalSince(recoveryLastUpdatedAt) < 5 * 60
        if automaticallyResume, isRecent,
           source.authorization == .authorized, source.hasFullAccuracy {
            // A Resume the app ended before its next fix is still owed that
            // fix's mark: see ``RecordingResumeMark``.
            resumeMark = .afterRecovery(points: session.points, pauses: session.metadata.pausedIntervals)
            startElevationUpdates(anchorElevation: lastAcceptedPoint?.elevation)
            startMotionUpdates()
            source.startRecordingUpdates(profile: resolvedEnergyProfile())
            phase = session.points.isEmpty ? .waitingForFix : .recording
            recoveryState = .resumed
        } else {
            phase = .paused
            recoveryState = .needsDecision(summary)
            // Nothing here reclaims the activity session this hike was started
            // with, so without this the location pill would outlive it.
            source.releaseOrphanedBackgroundActivity()
            rearmPausedMovementWatch(at: session.points.last?.coordinate)
        }
        publishSharedRecordingSnapshot(force: true)
    }

    /// Turns a requested Start into a session: precise location, a journal, a
    /// draft, then the sensors.
    ///
    /// Two of those steps wait, and a Discard, a Stop or a failure can land in
    /// either. So each wait is followed by asking whether this activation is
    /// still wanted, and one that is not leaves nothing behind: no failure, no
    /// draft, no sensors, and no journal of its own.
    func activateSessionIfPossible() async {
        guard startRequested, activationID == nil else { return }
        let activation = UUID()
        activationID = activation
        defer {
            if activationID == activation { activationID = nil }
        }
        if !source.hasFullAccuracy {
            await source.requestTemporaryFullAccuracy()
            guard isActivationWanted(activation) else { return }
        }
        guard source.hasFullAccuracy else {
            fail(.preciseLocationRequired, endLocationUpdates: false)
            return
        }
        guard let journal else {
            fail(.storageUnavailable, endLocationUpdates: false)
            return
        }
        do {
            try deleteOrphanedRecordingHikes()
        } catch {
            fail(error, endLocationUpdates: false)
            return
        }
        let id = UUID()
        // A recording that takes over from a hike under way began when that
        // hike did: see ``RecordingSeed``.
        let seed = carriedSeed
        let startedAt = seed?.startedAt ?? clock()
        do {
            try await journal.start(
                sessionID: id,
                startedAt: startedAt,
                carrying: seed?.points ?? []
            )
        } catch {
            guard isActivationWanted(activation) else { return }
            fail(.storage(error.publicLogText), endLocationUpdates: false)
            return
        }
        guard isActivationWanted(activation) else {
            await discardActivationJournal(id, journal: journal)
            return
        }
        do {
            _ = try ensureRecordingHike(sessionID: id, startedAt: startedAt)
        } catch {
            await discardActivationJournal(id, journal: journal)
            guard isActivationWanted(activation) else { return }
            fail(error, endLocationUpdates: false)
            return
        }
        initializeSessionState(id: id, startedAt: startedAt)
        adoptCarriedSeed(seed)
    }

    /// Whether the activation that began as `activation` is still the one a
    /// Start is waiting for.
    private func isActivationWanted(_ activation: UUID) -> Bool {
        activationID == activation && startRequested
    }

    /// Removes the journal an activation began, and only that one: a newer
    /// Start may have written its own since. See
    /// ``TrackJournal/discard(ifSessionIs:)``.
    private func discardActivationJournal(_ id: UUID, journal: TrackJournal) async {
        do {
            try await journal.discard(ifSessionIs: id)
        } catch {
            Self.logger.error(
                "Draft journal removal after an unfinished start: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    /// Consuming, because the resume mark belongs to the first point after a
    /// resume and to no other: see ``RecordingResumeMark``.
    private func consumeFlagsForNextPoint(takenAt timestamp: Date) -> RecordingPointFlags {
        var flags: RecordingPointFlags = []
        if resumeMark.take(forFixAt: timestamp) {
            flags.insert(.resumed)
        }
        switch latestMotionState {
        case .stationary: flags.insert(.motionStationary)
        case .nonPedestrian: flags.insert(.nonPedestrian)
        case .unknown, .pedestrian: break
        }
        return flags
    }

    /// - Parameter receivedAt: when the fix was delivered, for one handed over
    ///   later: the walk away from an auto-pause is kept until it is certain,
    ///   and a fix's age is judged against the moment it arrived. `nil` for a
    ///   fix arriving now.
    func accept(_ location: CLLocation, receivedAt: Date? = nil) {
        let now = receivedAt ?? clock()
        // A pause's own watch delivers here too, and its fixes are evidence of
        // moving, never part of the track. A pause the app made watches for
        // the walk away, and one the hiker made for the resume reminder.
        if phase == .paused {
            if autoPause.isPaused {
                observeWhileAutoPaused(location, receivedAt: now)
            } else {
                movementReminders?.recordingObserved(location)
            }
            return
        }
        guard phase == .waitingForFix || phase == .recording else { return }
        // Before either policy: both judge a fix's age against *now*, and a
        // cached fix from the walk to the trailhead is fresh by that. Only the
        // window knows the recording had not started when it was taken.
        guard fixWindow?.admits(location.timestamp) ?? false else { return }
        let isCurrent = LocationFixPolicy.accepts(
            location,
            maximumAge: LocationFixPolicy.foregroundMaximumAge,
            now: now
        )
        if isCurrent {
            // Rejected low-quality fixes stay visible as "Weak signal" while
            // the stricter recording policy waits for usable geometry.
            stats.horizontalAccuracy = location.horizontalAccuracy
        }
        let isKept = RecordingFixPolicy.accepts(
            location,
            after: lastAcceptedPoint,
            motionState: latestMotionState,
            now: now
        )
        let elevation = isKept ? elevationFilter.elevation(for: location) : nil
        // The watch for a stop reads every current fix, kept or not: one too
        // loose or too close to keep still shows a place being stayed at. A
        // fix that makes a stop is the stop's, and the recording is paused
        // from where the stop began.
        if isCurrent, observeForAutoPause(location, kept: isKept, elevation: elevation) { return }
        guard isKept else { return }
        var point = RecordingPoint(location: location, flags: consumeFlagsForNextPoint(takenAt: location.timestamp))
        point.elevation = elevation
        keep(point)
    }

    /// Adds a fix the policies accepted to the walk: the totals, the trace,
    /// the live match and the journal.
    private func keep(_ accepted: RecordingPoint) {
        // Before the append, so that the metres this fix adds can be credited
        // to a trail.
        let distanceBeforeFix = accumulator.distanceMeters
        accumulator.append(accepted)
        let previous = lastAcceptedPoint
        lastAcceptedPoint = accepted
        recentFixes.append(accepted)
        acceptedFixRevision &+= 1
        let liveMatchingEnabled = trailGraphProvider != nil
        if liveMatchingEnabled {
            liveMatchWindow.append(accepted)
        }
        trace.append(accepted, provisional: liveMatchingEnabled)
        stats.update(from: accumulator)
        // Credited to the matcher's last answer, stale or not: a fix routinely
        // lands mid-match, and waiting for a current one would credit nothing
        // on a densely sampled walk (``applyCurrentTrail(_:isCurrent:)``).
        trailNames.add(
            meters: accumulator.distanceMeters - distanceBeforeFix,
            on: stats.currentTrail?.name
        )
        // Only the first fix asks: see ``nameStartPlace(at:)``.
        nameStartPlace(at: accepted.coordinate)
        // The accumulator's answer, which the energy profile and the moving
        // time go by too, so that there is one rule for standing still.
        movementReminders?.recordingObserved(
            isStationary: accumulator.isStationary,
            at: clock()
        )
        stats.pointCount += 1
        stats.horizontalAccuracy = accepted.horizontalAccuracy
        phase = .recording
        // After the accumulator has seen this point, so that a stop widens the
        // distance filter on the fix that proved it.
        updateEnergyProfile()
        prefetchTrailGraphIfNeeded(around: accepted.coordinate, after: previous?.coordinate)
        scheduleLiveMatching()
        enqueueJournalOperation { journal in
            try await journal.append(accepted)
        }
        scheduleJournalFlush()
        schedulePendingWidgetFixMerge()
        publishSharedRecordingSnapshot(force: stats.pointCount == 1)
    }

    func startElevationUpdates(anchorElevation: Double? = nil) {
        elevationSource?.stop()
        elevationFilter.restart(at: anchorElevation)
        guard let elevationSource, elevationSource.isAvailable else { return }
        elevationSource.start { [weak self] relativeAltitude in
            onMainActor { [weak self] in
                self?.elevationFilter.update(relativeAltitude: relativeAltitude)
            }
        }
    }

    func startMotionUpdates() {
        motionSource?.stop()
        latestMotionState = .unknown
        guard let motionSource, motionSource.isAvailable else { return }
        motionSource.start { [weak self] state in
            onMainActor { [weak self] in
                self?.motionDidChange(to: state)
            }
        }
    }

    /// Downloads the region `coordinate` falls in, unless it is being fetched,
    /// is backing off, or was loaded and the hiker has not just arrived in it.
    ///
    /// `.loaded` means the provider had the region, not that it still does: it
    /// lets go of the least recently used. One the hiker is walking in stays,
    /// because live matching reads it on every fix, but one left behind can be
    /// gone on the way back. So arriving asks again, which costs no request
    /// while the region is still kept.
    ///
    /// - Parameter previous: The fix accepted before this one, or `nil` for
    ///   the first fix of a recording or of a resumed leg, which arrives too.
    func prefetchTrailGraphIfNeeded(
        around coordinate: CLLocationCoordinate2D,
        after previous: CLLocationCoordinate2D?
    ) {
        guard let trailGraphProvider,
              let region = trailGraphProvider.region(containing: coordinate) else { return }

        let previousFailures: Int
        switch trailGraphPrefetchStates[region] {
        case nil: previousFailures = 0
        case let .waiting(failures, retryAt):
            guard clock() >= retryAt else { return }
            previousFailures = failures
        case .fetching: return
        case .loaded:
            guard previous.flatMap(trailGraphProvider.region(containing:)) != region else { return }
            previousFailures = 0
        }

        trailGraphPrefetchStates[region] = .fetching
        startTrailGraphPrefetch(
            trailGraphProvider,
            around: coordinate,
            region: region,
            previousFailures: previousFailures
        )
    }

    private func startTrailGraphPrefetch(
        _ provider: any TrailGraphProviding,
        around coordinate: CLLocationCoordinate2D,
        region: TrailGraphRegion,
        previousFailures: Int
    ) {
        let expectedSessionID = sessionID
        let taskID = UUID()
        let task = Task { [weak self] in
            defer {
                if let self,
                   trailGraphPrefetchTasks[region]?.id == taskID {
                    trailGraphPrefetchTasks[region] = nil
                }
            }
            do {
                try await provider.prefetch(around: coordinate)
                guard let self,
                      !Task.isCancelled,
                      sessionID == expectedSessionID else { return }
                trailGraphPrefetchStates[region] = .loaded
                prefetchNeighboringTrailGraphRegions(around: coordinate)
            } catch is CancellationError {
                // A cancelled prefetch must not stay `.fetching`, which
                // `prefetchTrailGraphIfNeeded(around:after:)` reads as being
                // handled: the region would never be asked for again.
                guard let self,
                      sessionID == expectedSessionID,
                      trailGraphPrefetchTasks[region]?.id == taskID,
                      case .fetching? = trailGraphPrefetchStates[region]
                else { return }
                trailGraphPrefetchStates[region] = nil
                return
            } catch {
                guard let self,
                      !Task.isCancelled,
                      sessionID == expectedSessionID else { return }
                recordTrailGraphPrefetchFailure(
                    error,
                    region: region,
                    previousFailures: previousFailures
                )
            }
        }
        trailGraphPrefetchTasks[region] = (id: taskID, task: task)
    }

    private func recordTrailGraphPrefetchFailure(
        _ error: any Error,
        region: TrailGraphRegion,
        previousFailures: Int
    ) {
        let failures = previousFailures + 1
        var delay = trailGraphRetryPolicy.delay(
            afterFailures: failures,
            jitter: trailGraphRetryJitter()
        )
        if let providerError = error as? TrailGraphProviderError,
           case .rateLimited(let retryAfter) = providerError {
            delay = max(delay, retryAfter)
        }
        let retryAt = clock().addingTimeInterval(delay)
        trailGraphPrefetchStates[region] = .waiting(
            failures: failures,
            retryAt: retryAt
        )
        Self.logger.error(
            """
            Trail graph prefetch failed; retrying after \
            \(retryAt, privacy: .public): \
            \(error.publicLogText, privacy: .public)
            """
        )
    }

    func cancelTrailGraphPrefetches() {
        for entry in trailGraphPrefetchTasks.values {
            entry.task.cancel()
        }
        trailGraphPrefetchTasks.removeAll()
        trailGraphPrefetchStates.removeAll()
        neighborPrefetchTask?.cancel()
        neighborPrefetchTask = nil
    }

    /// Downloads the regions around the one that just landed, before the hiker
    /// reaches them or loses the connection.
    ///
    /// One at a time, because they are guesses, and a burst of them earns the
    /// `429` that the region underfoot then pays for. Speculative under
    /// ``TileNetworkPolicy``, because nobody is waiting.
    ///
    /// Failures are not recorded: a miss here must not put the arrival at that
    /// region into backoff.
    func prefetchNeighboringTrailGraphRegions(
        around coordinate: CLLocationCoordinate2D
    ) {
        guard let trailGraphProvider,
              trailGraphNetworkDecision(.speculative).isAllowed else { return }
        let neighbors = trailGraphProvider
            .neighboringRegionCoordinates(around: coordinate)
            .filter { neighbor in
                guard let region = trailGraphProvider.region(
                    containing: neighbor
                ) else { return false }
                return trailGraphPrefetchStates[region] == nil
            }
        guard !neighbors.isEmpty else { return }
        neighborPrefetchTask?.cancel()
        let expectedSessionID = sessionID
        neighborPrefetchTask = Task { [weak self] in
            for neighbor in neighbors {
                guard !Task.isCancelled else { return }
                try? await trailGraphProvider.prefetch(around: neighbor)
            }
            guard let self,
                  !Task.isCancelled,
                  sessionID == expectedSessionID else { return }
            neighborPrefetchTask = nil
        }
    }

    // MARK: Recovery helpers

    private func prepareRecoveredSession(
        from session: TrackJournalSession
    ) throws(RecordingFailure) -> (Hike, Date) {
        sessionID = session.metadata.sessionID
        sessionStartedAt = session.metadata.startedAt
        // Where the journal says the running leg began. A recovery that stays
        // paused reopens it again at ``resume()``.
        fixWindow = RecordingFixWindow(
            opensAt: session.metadata.pausedIntervals.last?.endedAt
                ?? session.metadata.startedAt
        )
        let recoveryLastUpdatedAt = session.metadata.lastUpdatedAt
        try deleteOrphanedRecordingHikes(except: session.metadata.sessionID)
        let recoveredHike = try ensureRecordingHike(
            sessionID: session.metadata.sessionID,
            startedAt: session.metadata.startedAt
        )
        return (recoveredHike, recoveryLastUpdatedAt)
    }

    private func mergeWidgetFixesAndReloadSession(
        _ session: inout TrackJournalSession,
        journal: TrackJournal
    ) async throws {
        try await mergePendingWidgetFixes(for: session.metadata.sessionID)
        // An ended walk is saved next, and the widget's copy of its fixes
        // goes. On temporary storage only the journal outlives that save.
        if session.metadata.endedAt != nil, !storageIsDurable, journalWriteFailure != nil {
            throw RecordingFailure.storageUnavailable
        }
        if let merged = try await journal.loadSession() {
            session = merged
        }
    }
}

// MARK: - CLLocationManagerDelegate

extension HikeRecorder: CLLocationManagerDelegate {
    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didUpdateLocations locations: [CLLocation]
    ) {
        let ordered = locations.sorted { $0.timestamp < $1.timestamp }
        // Synchronous on the main actor: the sort orders a batch only within
        // itself, and a task per delivery could let a later batch in first,
        // losing the older one to `RecordingFixPolicy`.
        onMainActor { [weak self] in
            guard let self else { return }
            for location in ordered {
                accept(location)
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(
        _ manager: CLLocationManager
    ) {
        // A task, because the authorized branch awaits.
        Task { @MainActor [weak self] in
            // Running or paused, or a Start waiting for its answer, whose
            // phase is `.waitingForFix`. A recovery and a Resume ask for
            // themselves after their last wait, a save needs no location, and
            // a discard leaves the phase as it was until its end.
            guard let self, isCapturingFixes || phase == .paused,
                  resumeID == nil, !isDiscarding else { return }
            switch source.authorization {
            case .notDetermined: return
            case .denied: locationWasTakenAway(.locationDenied)
            case .authorized:
                if sessionID != nil {
                    if !source.hasFullAccuracy {
                        locationWasTakenAway(.preciseLocationRequired)
                    }
                    return
                }
                await activateSessionIfPossible()
            }
        }
    }

    /// Fails the recording, with its last fixes written first: once the feed
    /// stops the app can be suspended, and the failure cancels the flush that
    /// was due.
    private func locationWasTakenAway(_ failure: RecordingFailure) {
        if sessionID != nil {
            enqueueJournalOperation { journal in
                try await journal.flush()
            }
        }
        fail(failure, endLocationUpdates: sessionID != nil)
    }
}
