//
//  RecordingResumeMark.swift
//  OpenHikes
//
//  Which of the phone's fixes opens a recording's next run after a pause:
//  the one marked `.resumed`, the boundary the saved route carries as
//  ``RouteBoundary/paused``.
//
//  ## One mark a pause
//
//  A Resume makes the phone's next kept fix the first of a new run. But the
//  widget samples too, and a fix it took after the Resume reaches the
//  journal at the next merge, marked there as the run's opener when nothing
//  came before it — see ``TrackJournal/opensRunAfterPause(at:pauses:recorded:lastAccepted:)``.
//  The phone's own first fix after that is then the second point of the
//  run, and marked as well it cut the leg walked between the two as a
//  pause: the widget's fix stood alone, and a walk of a fix, a pause, the
//  widget's fix and the phone's was ended at Stop as if nothing had been
//  walked (#1973).
//
//  Except within ``RecordingPreparation/widgetDuplicateSeconds`` of the
//  widget's fix, where normalization keeps the phone's fix in its place and
//  drops the widget's, mark and all. The phone's fix is the opener then,
//  and keeps the mark.
//
//  ## After a relaunch
//
//  A recording carried on after the app ended learns of a Resume only from
//  its journal: a pause that ended after the last point kept, or before a
//  fix the widget took that the merge marked. ``afterRecovery(points:pauses:)``
//  reads the same answer there, so the first fix of the relaunch opens the
//  run as it would have before the app ended.
//

import Foundation

/// Whether the phone's next kept fix opens a new run, and so is marked
/// `.resumed` — see this file's header.
nonisolated struct RecordingResumeMark: Equatable, Sendable {
    /// When the walk resumed, while no fix of the phone's has been kept
    /// since; `nil` when the next fix walks on.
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

    /// Reads a journal just merged, normalized: a fix at or after the
    /// resume that carries the mark is the opener, taken by the widget,
    /// since no fix of the phone's has been kept since.
    mutating func read(merged points: [RecordingPoint]) {
        guard let resumedAt else { return }
        widgetOpenerAt = points.first { point in
            point.timestamp >= resumedAt && point.flags.contains(.resumed)
        }?.timestamp
    }

    /// Whether the phone's fix taken at `timestamp`, kept now, opens the
    /// run. Spends the mark either way: one fix of the phone's after a
    /// Resume settles it.
    mutating func take(forFixAt timestamp: Date) -> Bool {
        guard isPending else { return false }
        defer { self = Self() }
        guard let widgetOpenerAt else { return true }
        // Within the window normalization keeps this fix in the widget's
        // place, so it carries the mark the widget's loses. A fix taken
        // before the widget's is the first after the Resume and opens the
        // run too, however far ahead of it.
        return timestamp.timeIntervalSince(widgetOpenerAt) <= RecordingPreparation.widgetDuplicateSeconds
    }

    /// The mark a recording carried on after a relaunch begins with, read
    /// off its journal: its points, normalized and with the widget's fixes
    /// merged, and its pauses.
    ///
    /// Pending when the last pause ended and no fix of the phone's was kept
    /// after it: the phone's first fix after the Resume, which would have
    /// carried the mark, never came before the app ended.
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
