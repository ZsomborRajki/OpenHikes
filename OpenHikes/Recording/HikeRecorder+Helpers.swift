//
//  HikeRecorder+Helpers.swift
//  OpenHikes
//
//  Private helper methods for HikeRecorder, split out to keep the main file
//  under the type-body-length and file-length limits.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData

// MARK: - Helpers

extension HikeRecorder {

    // MARK: Live matching

    func scheduleLiveMatching() {
        guard phase == .waitingForFix || phase == .recording,
              let trailGraphProvider,
              liveMatchWindow.count > 1 else {
            stats.clearCurrentTrail()
            return
        }
        guard liveMatchingTask == nil else {
            liveMatchNeedsRun = true
            return
        }

        liveMatchNeedsRun = false
        let points = Array(
            liveMatchWindow.prefix(Self.liveMatchingMaximumPoints + 1)
        )
        let expectedGeneration = trace.generation
        let expectedSessionID = sessionID
        let retainedStart = Self.liveWindowRetainedStart(in: points)
        let taskID = UUID()
        liveMatchingTaskID = taskID
        // `.utility` on the whole task: loading the graph is the same
        // background work, and the `@concurrent` match takes its priority from
        // here.
        liveMatchingTask = Task(priority: .utility) { [weak self] in
            await self?.performLiveMatchTask(
                points: points,
                retainedStart: retainedStart,
                expectedGeneration: expectedGeneration,
                expectedSessionID: expectedSessionID,
                taskID: taskID,
                trailGraphProvider: trailGraphProvider
            )
        }
    }

    func performLiveMatchTask(
        points: [RecordingPoint],
        retainedStart: Int,
        expectedGeneration: Int,
        expectedSessionID: UUID?,
        taskID: UUID,
        trailGraphProvider: any TrailGraphProviding
    ) async {
        let graph = await loadLiveGraph(for: points, provider: trailGraphProvider)
        guard !Task.isCancelled else { return }
        let match = await TrailMatcher.matchOffMain(points: points, graph: graph)

        guard isMatchStillValid(
            expectedSessionID: expectedSessionID,
            expectedGeneration: expectedGeneration,
            taskID: taskID
        ) else { return }
        liveMatchingTask = nil
        liveMatchingTaskID = nil

        guard !Task.isCancelled,
              phase == .waitingForFix || phase == .recording else {
            if liveMatchNeedsRun {
                scheduleLiveMatching()
            }
            return
        }

        let currentPrefix = liveMatchWindow.prefix(points.count)
        guard currentPrefix.count == points.count,
              zip(currentPrefix, points).allSatisfy({ (lhs, rhs) in
                  lhs.timestamp == rhs.timestamp
                      && lhs.latitude == rhs.latitude
                      && lhs.longitude == rhs.longitude
              }) else {
            scheduleLiveMatching()
            return
        }

        let newerPoints = Array(liveMatchWindow.dropFirst(points.count))
        guard applyMatchWindowUpdate(
            match: match,
            points: points,
            retainedStart: retainedStart,
            newerPoints: newerPoints,
            expectedGeneration: expectedGeneration
        ) else {
            if liveMatchNeedsRun {
                scheduleLiveMatching()
            }
            return
        }

        applyCurrentTrail(match.currentTrail, isCurrent: newerPoints.isEmpty)
        if liveMatchNeedsRun || !newerPoints.isEmpty {
            scheduleLiveMatching()
        }
    }

    /// Publishes what a finished match found about the trail underfoot.
    ///
    /// `isCurrent` is false when fixes arrived while the match was running,
    /// which is routine on a densely sampled walk. An overtaken verdict is
    /// kept and marked, or the name would flicker between the trail and
    /// nothing. Only a current match may clear it, which is how stepping off
    /// the path shows.
    func applyCurrentTrail(
        _ trail: RecordingTrailContext?,
        isCurrent: Bool
    ) {
        if isCurrent {
            stats.currentTrail = trail
            stats.isCurrentTrailStale = false
            return
        }
        // A stale match that found a trail beats an older answer, or none.
        stats.currentTrail = trail ?? stats.currentTrail
        stats.isCurrentTrailStale = stats.currentTrail != nil
    }

    func loadLiveGraph(
        for points: [RecordingPoint],
        provider: any TrailGraphProviding
    ) async -> TrailGraph {
        do {
            return try await provider.cachedGraph(
                covering: points.map(\.coordinate)
            ) ?? .empty
        } catch {
            Self.logger.error(
                "Live trail graph could not be loaded: \(error.publicLogText, privacy: .public)"
            )
            return .empty
        }
    }

    func isMatchStillValid(
        expectedSessionID: UUID?,
        expectedGeneration: Int,
        taskID: UUID
    ) -> Bool {
        liveMatchingTaskID == taskID
            && sessionID == expectedSessionID
            && trace.generation == expectedGeneration
    }

    func applyMatchWindowUpdate(
        match: TrailMatchResult,
        points: [RecordingPoint],
        retainedStart: Int,
        newerPoints: [RecordingPoint],
        expectedGeneration: Int
    ) -> Bool {
        var retainedPoints = Array(points[retainedStart...])
        let stablePoints: [RecordingPoint]
        let provisionalPoints: [RecordingPoint]
        if retainedStart > 0 {
            let cutoff = points[retainedStart].timestamp
            stablePoints = match.points.filter { point in
                point.timestamp <= cutoff
            }
            provisionalPoints = match.points.filter { point in
                point.timestamp >= cutoff
            }
            if let matchedBoundary = match.points.last(where: { point in
                point.timestamp <= cutoff
            }) {
                retainedPoints[0] = matchedBoundary
            }
        } else {
            stablePoints = []
            provisionalPoints = match.points
        }

        guard trace.applyLiveMatch(
            committing: stablePoints,
            provisional: provisionalPoints + newerPoints,
            expectedGeneration: expectedGeneration
        ) else { return false }

        liveMatchWindow = retainedPoints + newerPoints
        return true
    }

    nonisolated static func liveWindowRetainedStart(
        in points: [RecordingPoint]
    ) -> Int {
        guard points.count > 2 else { return 0 }
        let latest = points[points.count - 1].timestamp
        let earliest = latest.addingTimeInterval(-liveMatchingDuration)
        var start = max(0, points.count - liveMatchingMaximumPoints)
        while start < points.count - 2,
              points[start + 1].timestamp < earliest {
            start += 1
        }
        return start
    }

    func cancelLiveMatching(clearWindow: Bool) {
        liveMatchingTask?.cancel()
        liveMatchingTask = nil
        liveMatchingTaskID = nil
        liveMatchNeedsRun = false
        stats.clearCurrentTrail()
        if clearWindow {
            liveMatchWindow = []
        }
    }

    // MARK: Gap distances

    /// The pedometer distance for each leg that needs corroborating.
    ///
    /// Asked for all at once, because each is a round trip to the motion
    /// daemon and the hiker is watching Stop's spinner. Keyed by index,
    /// because a task group finishes in any order.
    func gapDistances(for points: [RecordingPoint]) async -> [Int: Double] {
        guard let distanceEvidenceSource, points.count > 1 else { return [:] }
        let legs = (1..<points.count).filter { index in
            TrailMatcher.needsDistanceEvidence(
                from: points[index - 1],
                to: points[index]
            )
        }
        guard !legs.isEmpty else { return [:] }

        return await withTaskGroup(
            of: (Int, Double)?.self,
            returning: [Int: Double].self
        ) { group in
            for index in legs {
                let from = points[index - 1].timestamp
                let to = points[index].timestamp
                group.addTask {
                    guard let distance = await distanceEvidenceSource.distance(
                        from: from,
                        to: to
                    ), distance.isFinite, distance >= 0 else { return nil }
                    return (index, distance)
                }
            }
            var distances: [Int: Double] = [:]
            for await result in group {
                if let result { distances[result.0] = result.1 }
            }
            return distances
        }
    }

    // MARK: Sensors

    /// Releases the sensors of a recording that is over: stopped, discarded or
    /// failed. The reminders end with it, because no recording is left to
    /// remind anybody about. A pause goes through ``parkLocationSensors()``
    /// instead.
    func stopLocationSensors() {
        source.stopRecordingUpdates()
        elevationSource?.stop()
        motionSource?.stop()
        movementReminders?.recordingDidEnd()
    }

    // MARK: Journal

    /// Queues a write to the journal, whose failure never ends the recording:
    /// see ``write(to:_:)``.
    func enqueueJournalOperation(
        _ operation: @escaping @Sendable (TrackJournal) async throws -> Void
    ) {
        guard let journal else {
            fail(.storageUnavailable)
            return
        }
        journalQueue.enqueue { [weak self] in
            await Self.write(to: journal, operation)
            await self?.readJournalWriteFailure()
        }
    }

    func scheduleJournalFlush() {
        guard journalFlushTask == nil else { return }
        let delay = journalFlushDelay
        journalFlushTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            journalFlushTask = nil
            enqueueJournalOperation { journal in
                try await journal.flush()
            }
        }
    }

    // MARK: Widget fix merge

    func schedulePendingWidgetFixMerge() {
        guard phase == .waitingForFix
                || phase == .recording
                || phase == .paused,
              pendingFixMergeTask == nil,
              // Each merge reads the whole journal, and one that cannot be
              // written would be made again at every fix. The widget keeps its
              // fixes meanwhile, and Stop asks for them itself.
              journalWriteFailure == nil,
              let sessionID,
              sharedStateStore != nil else { return }
        pendingFixMergeTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await mergePendingWidgetFixes(for: sessionID)
            } catch {
                Self.logger.error(
                    "Widget fixes could not be merged: \(error.publicLogText, privacy: .public)"
                )
            }
            pendingFixMergeTask = nil
        }
    }

    /// Throws when the journal could not be read to merge into, with the
    /// widget's fixes left where they are: a Stop that went on would count, or
    /// save, a walk without them. A write that fails is only owed.
    func mergePendingWidgetFixes(for expectedSessionID: UUID) async throws {
        guard sessionID == expectedSessionID,
              let sharedStateStore,
              let journal else { return }

        let fixes: [SharedRecordingFix]
        do {
            fixes = try await sharedStateStore.pendingFixes(
                for: expectedSessionID
            )
        } catch {
            Self.logger.error(
                "Pending widget fixes could not be read: \(error.localizedDescription, privacy: .public)"
            )
            return
        }
        guard !fixes.isEmpty else { return }

        // Once the queue drains, the journal has every fix accepted before
        // now. One arriving later needs no ordering, because the merge
        // deduplicates by timestamp.
        await journalQueue.drain()
        guard sessionID == expectedSessionID else { return }
        if case .failed = phase { return }
        let mergedCount = try await journal.mergeWidgetFixes(
            fixes.map(RecordingPoint.init(sharedFix:))
        )

        // The widget's copies go only once the journal's file has them. Left
        // behind they are safe: the next merge deduplicates by timestamp.
        let landed = await Self.write(to: journal) { try await $0.flush() }
        await readJournalWriteFailure()
        if landed {
            do {
                try await sharedStateStore.removePendingFixes(
                    ids: Set(fixes.map(\.id))
                )
            } catch {
                Self.logger.error(
                    "Merged widget fixes could not be cleared: \(error.localizedDescription, privacy: .public)"
                )
            }
        }

        guard mergedCount > 0 else { return }
        await refreshLiveStateAfterJournalMerge(
            expectedSessionID: expectedSessionID,
            journal: journal
        )
    }

    /// How many times
    /// ``refreshLiveStateAfterJournalMerge(expectedSessionID:journal:)``
    /// re-reads the journal when a fix lands while it is reading.
    ///
    /// Each pass loads and normalizes every point, so the longer the hike, the
    /// likelier another fix lands inside it, and the loop needs a cap. Giving
    /// up is safe: the live state keeps its values, the journal has the merged
    /// points, and the next merge or Stop reads them.
    static let journalMergeRefreshAttemptLimit = 3

    /// Rebuilds the live stats and trace from the journal after widget fixes
    /// were merged into it. A fix accepted while the load is in flight would
    /// be missing from it, so it loads again, up to
    /// ``journalMergeRefreshAttemptLimit`` times.
    func refreshLiveStateAfterJournalMerge(
        expectedSessionID: UUID,
        journal: TrackJournal
    ) async {
        for _ in 0..<Self.journalMergeRefreshAttemptLimit {
            guard sessionID == expectedSessionID else { return }
            let revision = acceptedFixRevision
            await journalQueue.drain()
            guard sessionID == expectedSessionID else { return }
            if case .failed = phase { return }

            do {
                guard let mergedSession = try await journal.loadSession() else { return }
                let points = mergedSession.points
                let normalized = await RecordingPreparation
                    .normalizedPointsOffMain(points)
                guard acceptedFixRevision == revision,
                      sessionID == expectedSessionID else { continue }
                lastAcceptedPoint = normalized.last
                rebuildLiveState(from: normalized)
                // A widget fix the merge marked as the run's opener takes the
                // mark from the phone's next fix: see ``RecordingResumeMark``.
                resumeMark.read(merged: normalized)
                publishSharedRecordingSnapshot(force: true)
                return
            } catch {
                Self.logger.error(
                    "Live state kept its pre-merge value: \(error.publicLogText, privacy: .public)"
                )
                return
            }
        }
        Self.logger.notice(
            "Live state kept its pre-merge value: a fix landed inside every refresh attempt"
        )
    }

    // MARK: Shared state

    func publishSharedRecordingSnapshot(force: Bool) {
        guard let sessionID, let sessionStartedAt else { return }
        let now = clock()
        // Without the route: this runs once per accepted fix, the Live
        // Activity draws no map, and decimating the trace is real work. The
        // line is attached below, once the widget's throttle has let the write
        // through.
        var snapshot = SharedRecordingSnapshot(
            sessionID: sessionID,
            startedAt: sessionStartedAt,
            distanceMeters: stats.distanceMeters,
            pointCount: stats.pointCount,
            polyline: [],
            elevationGainMeters: stats.elevationGainMeters,
            averageSpeedMetersPerSecond: stats.averageSpeedMetersPerSecond,
            elapsedSeconds: elapsedSeconds(),
            isCapturingFixes: isCapturingFixes,
            updatedAt: now
        )
        publishRecordingActivity(snapshot)

        guard sharedStateStore != nil else { return }
        let firstPoint = stats.pointCount == 1
            && lastSharedSnapshotPointCount == 0
        let intervalElapsed = lastSharedSnapshotAt.map { snapshotDate in
            now.timeIntervalSince(snapshotDate) >= Self.sharedSnapshotInterval
        } ?? true
        guard force || firstPoint || intervalElapsed else { return }

        let line = trace.widgetPolyline()
        snapshot.polyline = line.polyline
        snapshot.pauseIndices = line.pauseIndices.isEmpty ? nil : line.pauseIndices
        lastSharedSnapshotAt = now
        lastSharedSnapshotPointCount = stats.pointCount
        let reloadWidget = force || firstPoint
        let widgetSnapshot = snapshot
        enqueueSharedStateOperation { store in
            try await store.save(widgetSnapshot, reloadWidget: reloadWidget)
        }
    }

    /// Hands the Lock Screen the figures the widget gets, on every publish.
    /// ``HikeLiveActivityController`` owns the throttle.
    private func publishRecordingActivity(_ snapshot: SharedRecordingSnapshot) {
        guard let liveActivityController else { return }
        // A failed session has no panel:
        // `fail(_:endLocationUpdates:endsActivity:)` took it down, or a
        // refused resume left its own up as it was. The recorder stays
        // `isActive`, so a scene transition still publishes for the widget,
        // and a publish let through here would start a second panel reporting
        // the failed recording as paused.
        if case .failed = phase { return }
        liveActivityController.update(
            HikeActivityRequest(
                attributes: recordingActivityAttributes(for: snapshot),
                state: .init(
                    recording: snapshot,
                    elapsedSeconds: elapsedSeconds()
                )
            )
        )
    }

    /// The draft hike's title and tint, which the rest of the app shows for
    /// this recording. The generic title covers the time before the draft
    /// exists or has been read again.
    func recordingActivityAttributes(
        for snapshot: SharedRecordingSnapshot
    ) -> HikeActivityAttributes {
        .recording(
            from: snapshot,
            title: currentHike?.displayTitle ?? (snapshot.isCapturingFixes
                ? String(localized: "Recording Hike")
                : String(localized: "Recording Paused")),
            tintHex: currentHike?.tintHex ?? Hike.defaultTintHex
        )
    }

    func enqueueSharedStateOperation(
        _ operation: @escaping @Sendable (
            any RecordingSharedStateStoring
        ) async throws -> Void
    ) {
        guard let sharedStateStore else { return }
        sharedStateQueue.enqueue {
            do {
                try await operation(sharedStateStore)
            } catch {
                Self.logger.error(
                    "Recording widget state update failed: \(error.localizedDescription, privacy: .public)"
                )
            }
        }
    }

    func clearSharedRecordingState(sessionID: UUID?) async {
        guard let sharedStateStore else { return }
        await sharedStateQueue.drain()
        do {
            try await sharedStateStore.clear(sessionID: sessionID)
        } catch {
            Self.logger.error(
                "Recording widget state could not be cleared: \(error.localizedDescription, privacy: .public)"
            )
        }
        lastSharedSnapshotAt = nil
        lastSharedSnapshotPointCount = 0
    }

    /// Takes the recording's activity off the Lock Screen, one left behind by
    /// an earlier launch included.
    ///
    /// Separate from ``clearSharedRecordingState(sessionID:)``, which waits on
    /// a queue and returns early without an App Group: the panel must come
    /// down either way.
    ///
    /// - Parameter outcome: `.finished` leaves the walk's totals up for a few
    ///   minutes; `.abandoned` removes the activity at once. An unowned panel
    ///   is always removed at once.
    func endRecordingActivity(_ outcome: RecordingActivityOutcome) {
        guard let liveActivityController else { return }
        guard let subject = liveActivityController.activeSubject,
              subject.isRecording else {
            // A Live Activity outlives its process, so a launch that finds no
            // recording can hold no handle to the panel the last one left up.
            // Left alone, it would go on reporting a walk that no longer
            // exists.
            //
            // `.recording` alone, because a followed trail from the previous
            // launch is still a walk the hiker is on. A no-op when no such
            // panel is up.
            liveActivityController.endUnowned(.recording)
            return
        }
        switch outcome {
        case .finished:
            liveActivityController.end(
                subject: subject,
                finalState: finishedRecordingState(),
                dismissAfter: HikeLiveActivityController.finishedDismissAfter
            )
        case .abandoned:
            liveActivityController.end(
                subject: subject,
                finalState: nil,
                dismissAfter: nil
            )
        }
    }

    enum RecordingActivityOutcome {
        case finished
        case abandoned
    }

    /// Read from the recorder, because the state the activity last received is
    /// up to a throttle interval old and would round a finished walk down.
    private func finishedRecordingState() -> HikeActivityAttributes.ContentState {
        HikeActivityAttributes.ContentState(
            distanceMeters: stats.distanceMeters,
            elevationGainMeters: stats.elevationGainMeters,
            averageSpeedMetersPerSecond: stats.averageSpeedMetersPerSecond,
            pointCount: stats.pointCount,
            runState: .finished,
            elapsedSeconds: elapsedSeconds(),
            updatedAt: clock()
        )
    }

    // MARK: Live state rebuild

    func rebuildLiveState(from points: [RecordingPoint]) {
        cancelLiveMatching(clearWindow: true)
        recentFixes.replace(with: points)
        accumulator = RecordingDistanceAccumulator()
        for point in points {
            accumulator.append(point)
        }
        stats.update(from: accumulator)
        stats.pointCount = points.count
        stats.horizontalAccuracy = points.last?.horizontalAccuracy
        if trailGraphProvider != nil, !points.isEmpty {
            let windowStart = Self.liveWindowRetainedStart(in: points)
            liveMatchWindow = Array(points[windowStart...])
            let stable = windowStart > 0
                ? Array(points[...windowStart])
                : []
            trace.replace(stable: stable, provisional: liveMatchWindow)
            scheduleLiveMatching()
        } else {
            trace.replace(with: points)
        }
    }

}
