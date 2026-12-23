//
//  RecordingResumeMark.swift
//  OpenHikes
//
//  Which of the phone's fixes opens a recording's next run after a pause: the
//  one marked `.resumed`, which the saved route carries as
//  ``RouteBoundary/paused``.
//
//  One mark a pause. The widget samples too, and a fix it took after the
//  Resume is marked as the run's opener by the merge
//  (``TrackJournal/opensRunAfterPause(at:pauses:recorded:lastAccepted:)``).
//  The phone's next fix is then the run's second point: marked as well, it
//  would cut the leg between the two as a pause.
//
//  Except within ``RecordingPreparation/widgetDuplicateSeconds`` of the
//  widget's fix, where normalization keeps the phone's fix in its place and
//  drops the widget's, mark and all. The phone's fix is the opener then, and
//  keeps the mark.

import Foundation

/// Whether the phone's next kept fix opens a new run, and so is marked
/// `.resumed`.
nonisolated struct RecordingResumeMark: Equatable, Sendable {
    /// When the walk resumed, while no fix of the phone's has been kept since;
    /// `nil` when the next fix walks on.
    private(set) var resumedAt: Date?
    /// The widget's fix a merge marked as the run's opener, while
    /// ``resumedAt`` waits for the phone's.
    private(set) var widgetOpenerAt: Date?

    /// Whether the phone's next kept fix may be the run's opener.
    var isPending: Bool { resumedAt != nil }

    /// The walk resumed at `date`: the next fix opens the run.
    mutating func resume(at date: Date) {
        resumedAt = date
        widgetOpenerAt = nil
    }

    /// Reads a journal just merged, normalized: a marked fix at or after the
    /// resume is the widget's, since none of the phone's has been kept since.
    mutating func read(merged points: [RecordingPoint]) {
        guard let resumedAt else { return }
        widgetOpenerAt = points.first { point in
            point.timestamp >= resumedAt && point.flags.contains(.resumed)
        }?.timestamp
    }

    /// Whether the phone's fix taken at `timestamp`, kept now, opens the run.
    /// Spends the mark either way.
    mutating func take(forFixAt timestamp: Date) -> Bool {
        guard isPending else { return false }
        defer { self = Self() }
        guard let widgetOpenerAt else { return true }
        // A fix taken before the widget's is the first after the Resume, so it
        // opens the run however far ahead it is.
        return timestamp.timeIntervalSince(widgetOpenerAt) <= RecordingPreparation.widgetDuplicateSeconds
    }

    /// The mark a recording carried on after a relaunch begins with, read off
    /// its journal: its points, normalized and with the widget's fixes merged,
    /// and its pauses. Pending when the last pause ended and no fix of the
    /// phone's was kept after it.
    static func afterRecovery(
        points: [RecordingPoint],
        pauses: [RecordingPauseInterval]
    ) -> Self {
        var mark = Self()
        guard let lastResume = pauses.last?.endedAt else { return mark }
        let since = points.filter { $0.timestamp >= lastResume }
        guard since.allSatisfy({ $0.flags.contains(.widgetSourced) }) else { return mark }
        mark.resume(at: lastResume)
        mark.read(merged: since)
        return mark
    }
}
