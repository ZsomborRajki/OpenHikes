//
//  RecordedWalk.swift
//  OpenHikes
//
//  The walk a saved recording was, written once, as the recording becomes a
//  `Hike`. Its coverage is the whole route by construction, because the line
//  was drawn by walking it, and it leads the hike's History.
//
//  Both figures it is measured by come from the prepared points, never from
//  the clock or the journal's metadata: see
//  ``PreparedRecording/routeLengthMeters`` and
//  ``PreparedRecording/recordedSeconds``.

import Foundation
import OpenHikesData
import SwiftData

extension HikeWalk {
    /// The row a finished recording leaves in its own History, or `nil` for a
    /// session that was never finished or a route of no length.
    ///
    /// Not held to ``TrailWalkPolicy/minimumCoverageMeters``, which keeps a
    /// glance at a trailhead out of a trail's History: a recording the hiker
    /// saved is never that.
    static func recorded(
        _ metadata: TrackJournalMetadata,
        prepared: PreparedRecording
    ) -> HikeWalk? {
        guard let endedAt = metadata.endedAt else { return nil }
        // Not the hike's distance: see
        // ``PreparedRecording/routeLengthMeters``.
        return recorded(
            hikeID: metadata.sessionID,
            startedAt: prepared.startedAt,
            endedAt: endedAt,
            // They bound the walk, and its active time is measured apart: see
            // ``PreparedRecording/recordedSeconds``.
            activeSeconds: prepared.recordedSeconds,
            routeLengthMeters: prepared.routeLengthMeters,
            route: prepared.route
        )
    }

    /// The row from figures already measured: by the recorder at Stop, or by
    /// ``WatchWalkImport`` from the line a watch recorded. `nil` for a route
    /// of no length, which gives coverage nothing to be a fraction of.
    nonisolated static func recorded(
        hikeID: UUID,
        startedAt: Date,
        endedAt: Date,
        activeSeconds: TimeInterval,
        routeLengthMeters routeLength: Double,
        route: [RouteCoordinate]
    ) -> HikeWalk? {
        guard routeLength > 0 else { return nil }
        return HikeWalk(
            hikeID: hikeID,
            startedAt: startedAt,
            endedAt: endedAt,
            activeSeconds: activeSeconds,
            // Low to high, because a recording's route is stored the way it
            // was walked.
            coveredIntervals: [0, routeLength],
            furthestDistanceMeters: routeLength,
            routeDistanceMeters: routeLength,
            endReason: .recorded,
            // The line the hike is saved with, so that the History can tell
            // this walk's stretches from an edit made later.
            routeRevision: TrailWalkRecord.routeRevision(of: route)
        )
    }
}

extension HikeRecorder {
    /// Writes the recording's own walk beside the hike being saved, and hands
    /// the row back so that a refused commit can take it away again.
    ///
    /// Inserted and not saved: the row and the finalized hike land in one
    /// `save`, or a process that exited between two would leave a walk
    /// pointing at a hike still marked as recording.
    func insertRecordedWalk(
        for hike: Hike,
        session: TrackJournalSession,
        prepared: PreparedRecording
    ) -> HikeWalk? {
        // `persist` returns an already-saved hike before this, so no second
        // row for one recording can be written.
        guard let walk = HikeWalk.recorded(session.metadata, prepared: prepared) else { return nil }
        container.mainContext.insert(walk)
        walk.hike = hike
        return walk
    }

    /// Takes the inserted row back by hand, for a save the store refused.
    ///
    /// Never through `ModelContext.rollback()`, which would discard every
    /// other pending edit in this shared main context. On iOS 27.0 a rollback
    /// of this pair also left the draft's walks unreadable: the next read of
    /// them trapped inside SwiftData.
    func discardRecordedWalk(_ walk: HikeWalk?) {
        guard let walk else { return }
        walk.hike = nil
        container.mainContext.delete(walk)
    }
}
