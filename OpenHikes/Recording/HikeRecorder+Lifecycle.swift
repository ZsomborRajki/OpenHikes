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
            fail(.storage(error.localizedDescription), endLocationUpdates: false)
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
            fail(error, endLocationUpdates: false)
            return
        }
        if !recoveredHike.isRecording {
            phase = .saving
            await finishSavedSession(session, journal: journal)
            return
        }
        do {
            try await journal.reopenForAppending()
        } catch {
            fail(.storage(error.localizedDescription), endLocationUpdates: false)
            return
        }
        guard await mergeWidgetFixesAndReloadSession(&session, journal: journal) else { return }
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
        // The town this walk started in was held by the launch that asked,
        // and went with it, so it is asked again, about the same first point.
        // A finished walk is saved here, as Stop would have saved it, which
        // can be before the answer is back: it is then named as one the
        // lookup found nothing for.
        nameStartPlace(at: session.points.first?.coordinate)
        if session.metadata.endedAt != nil {
            phase = .saving
            // Its graph is read once, and this can run ahead of the downloaded
            // areas' opening — see ``downloadsOpened``.
            await downloadsOpened?()
            do {
                _ = try await finishPreparedSession(session, journal: journal)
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
            // fix's mark — see ``RecordingResumeMark``.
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
            // with, so without this the location pill would outlive the
            // decision not to resume — and stay tappable, pointing at a
            // recording that is sitting paused rather than running.
            source.releaseOrphanedBackgroundActivity()
            rearmPausedMovementWatch(at: session.points.last?.coordinate)
        }
        publishSharedRecordingSnapshot(force: true)
    }

    /// Turns a requested Start into a session: precise location, a journal, a
    /// draft, then the sensors.
    ///
    /// Two of those steps wait — the precision sheet for as long as the hiker
    /// leaves it up — and the recording controls are independent surfaces, so
    /// a Discard, a Stop or a failure can land in either wait. Each wait is
    /// therefore followed by asking whether this activation is still the one
    /// wanted, and one that is not leaves nothing behind: no failure, no
    /// draft, no sensors, and no journal of its own (#967).
    func activateSessionIfPossible() async {
        guard startRequested, sessionID == nil, activationID == nil else { return }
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
        // A recording that takes over from a hike already under way began
        // when that hike did — see ``RecordingSeed``.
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
            fail(.storage(error.localizedDescription), endLocationUpdates: false)
            return
        }
        guard isActivationWanted(activation) else {
            await discardActivationJournal(id, journal: journal)
            return
        }
        do {
            _ = try ensureRecordingHike(sessionID: id, startedAt: startedAt, title: nil)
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
    /// Start is waiting for: nothing has cleared it, nothing has given up on
    /// the Start, and no session has been made in the meantime.
    private func isActivationWanted(_ activation: UUID) -> Bool {
        activationID == activation && startRequested && sessionID == nil
    }

    /// Removes the journal an activation began, and only that one — a newer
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

    /// Consuming, because the resume mark is a one-shot: it belongs to the
    /// first point after a resume and to no other — see
    /// ``RecordingResumeMark``.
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

    /// - Parameter receivedAt: when the fix was delivered, for one handed
    ///   over later: the walk away from an auto-pause is kept until it is
    ///   certain, and a fix's age is judged against the moment it arrived.
    ///   `nil` for a fix arriving now.
    func accept(_ location: CLLocation, receivedAt: Date? = nil) {
        let now = receivedAt ?? clock()
        // A paused recording writes nothing, matches nothing and draws
        // nothing — but it may still be watching, and this is the only place
        // a fix from that watch arrives. Handed on before the phase guard
        // rather than inside it, because everything below is about a fix that
        // becomes part of the track and none of it applies to one that is
        // only evidence the hiker has moved. A pause the app made watches for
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
        // cached fix from the walk to the trailhead is fresh by that measure.
        // Only the window knows the recording had not started when it was
        // taken (#749).
        guard fixWindow?.admits(location.timestamp) ?? false else { return }
        let isCurrent = LocationFixPolicy.accepts(
            location,
            maximumAge: LocationFixPolicy.foregroundMaximumAge,
            now: now
        )
        if isCurrent {
            // Keep rejected low-quality fixes visible as "Weak signal" while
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
        // The watch for a stop reads every fix that says where the hiker is
        // now, kept or not: a fix too loose or too close to keep is still
        // evidence of a place being stayed at. One that makes a stop of it is
        // the stop's, and the recording is paused from where the stop began.
        if isCurrent, observeForAutoPause(location, kept: isKept, elevation: elevation) { return }
        guard isKept else { return }
        var point = RecordingPoint(location: location, flags: consumeFlagsForNextPoint(takenAt: location.timestamp))
        point.elevation = elevation
        keep(point)
    }

    /// Adds a fix the policies accepted to the walk: the totals, the trace,
    /// the live match and the journal.
    private func keep(_ accepted: RecordingPoint) {
        // Read before the append, so the metres this fix adds can be
        // attributed to the trail they were walked on — see just below.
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
        trace.append(accepted.coordinate, provisional: liveMatchingEnabled)
        stats.update(from: accumulator)
        // The metres this fix bought, credited to whatever the live matcher
        // last called the ground underfoot. Deliberately the *last* answer
        // rather than a current one: matching a window takes long enough that
        // a fix routinely lands mid-match, which is why the readout keeps a
        // stale verdict rather than blanking it — see ``applyCurrentTrail``.
        // A trail from thirty seconds ago is still very likely the trail, and
        // the alternative is crediting nothing on a densely-sampled walk.
        //
        // Nothing here is a claim about where the hiker was; it is a tally of
        // what the matcher said while they walked. The measurement of where
        // the route actually ran is still ``TrailMatcher``'s, made over the
        // whole track once the recording is finished.
        trailNames.add(
            meters: accumulator.distanceMeters - distanceBeforeFix,
            on: stats.currentTrail?.name
        )
        // The first fix a recording accepts is where the walk started, and
        // its town names the walk when no trail does. Only that fix asks —
        // see ``nameStartPlace(at:)``.
        nameStartPlace(at: accepted.coordinate)
        // The accumulator's own answer rather than a second opinion: it is
        // already what the energy profile, the saved distance and the moving
        // time are decided by, and a stillness rule of this feature's own
        // would be a fourth.
        movementReminders?.recordingObserved(
            isStationary: accumulator.isStationary,
            at: clock()
        )
        stats.pointCount += 1
        stats.horizontalAccuracy = accepted.horizontalAccuracy
        // Explicitly conditional, not `phase = .recording`. `@Observable`'s
        // expansion happens to skip a write that compares equal, so the
        // unconditional form is quiet *today* — but only because `Phase` is
        // `Equatable`. Give one case a non-`Equatable` payload and every body
        // reading `phase` (this view's, and the whole hikes sheet's via
        // `isActive`) silently starts re-rendering at fix rate, blowing the
        // one-invalidation-per-phase-change budget. Say it out loud.
        if phase != .recording {
            phase = .recording
        }
        // After the accumulator has seen this point, so a hiker who has just
        // stopped moving gets the wider distance filter on the strength of the
        // fix that proved it rather than one fix later.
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
    /// `.loaded` means the provider had the region, not that it still does:
    /// the provider keeps a bounded number of regions and lets go of the
    /// least recently used. A region the hiker is walking in stays, because
    /// live matching reads it on every fix; one left behind on an
    /// out-and-back, or sat in through a pause spent browsing other hikes,
    /// can be gone when the hiker is back in it. So arriving asks again, and
    /// a region still in the cache answers that without a request.
    ///
    /// - Parameter previous: The fix accepted before this one, or `nil` for
    ///   the first fix of a recording or of a resumed leg. Arriving means
    ///   coming from another region, or from no fix at all.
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

        trailGraphPrefetchStates[region] = .fetching(
            previousFailures: previousFailures
        )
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
                // `prefetch` now propagates cancellation, so this path is
                // reachable where it previously was not. A cancelled prefetch
                // must not leave its region pinned in `.fetching`: that is the
                // state `prefetchTrailGraphIfNeeded(around:)` reads to
                // decide the region is already being handled, so a stranded
                // one is never retried and the region silently never gets a
                // graph.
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
            \(error.localizedDescription, privacy: .public)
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

    /// Downloads the regions around the one that just landed, so the graph is
    /// on disk before the hiker reaches them — or before the connection that
    /// would have fetched them is gone.
    ///
    /// Serial, and deliberately so: these are guesses, and Overpass is a
    /// shared service that rate-limits. Eight parallel queries for regions the
    /// hiker may never enter is exactly the burst that earns a 429 for the
    /// region they are standing in. Speculative under
    /// ``TileNetworkPolicy`` for the same reason it exists there — nobody is
    /// waiting for these, so they are the first thing to give up on cellular,
    /// in Low Power Mode, or on a warm device.
    ///
    /// Failures are not recorded. A miss here must not put the *arrival* at
    /// that region into backoff, because by then it will be the one fetch
    /// somebody is actually waiting for.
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
        startRequested = true
        try deleteOrphanedRecordingHikes(except: session.metadata.sessionID)
        let recoveredHike = try ensureRecordingHike(
            sessionID: session.metadata.sessionID,
            startedAt: session.metadata.startedAt,
            title: session.metadata.title
        )
        return (recoveredHike, recoveryLastUpdatedAt)
    }

    private func mergeWidgetFixesAndReloadSession(
        _ session: inout TrackJournalSession,
        journal: TrackJournal
    ) async -> Bool {
        await mergePendingWidgetFixes(for: session.metadata.sessionID)
        if case .failed = phase { return false }
        do {
            if let merged = try await journal.loadSession() {
                session = merged
            }
        } catch {
            fail(.storage(error.localizedDescription), endLocationUpdates: false)
            return false
        }
        return true
    }
}

// MARK: - CLLocationManagerDelegate

extension HikeRecorder: CLLocationManagerDelegate {
    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didUpdateLocations locations: [CLLocation]
    ) {
        let ordered = locations.sorted { $0.timestamp < $1.timestamp }
        // Synchronous on the main actor rather than a task per delivery. The
        // sort above only orders a batch *within itself*; it is `onMainActor`
        // that keeps two consecutive batches from arriving out of order and
        // losing the older one to `RecordingFixPolicy`'s `interval > 0` guard.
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
        // Still a task, and deliberately: the authorized branch awaits, and an
        // authorization change arrives once per session rather than once per
        // fix, so the allocation this saves elsewhere is not worth an
        // `assumeIsolated` on a path that has to suspend anyway.
        Task { @MainActor [weak self] in
            guard let self, startRequested else { return }
            switch source.authorization {
            case .notDetermined: return
            case .denied: fail(.locationDenied, endLocationUpdates: sessionID != nil)
            case .authorized:
                if sessionID != nil {
                    if !source.hasFullAccuracy {
                        fail(.preciseLocationRequired)
                    }
                    return
                }
                await activateSessionIfPossible()
            }
        }
    }
}
