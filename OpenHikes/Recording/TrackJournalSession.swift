//
//  TrackJournalSession.swift
//  OpenHikes
//
//  What `TrackJournal` reads back: the session's metadata, written beside the
//  journal as JSON, and the points decoded from its records.

import Foundation

nonisolated struct RecordingPauseInterval: Codable, Equatable, Sendable {
    var startedAt: Date
    var endedAt: Date?

    /// Whether `date` falls inside the pause, its two ends left out: the fix a
    /// pause began on and the one it resumed on are both part of the walk.
    func contains(_ date: Date) -> Bool {
        date > startedAt && endedAt.map { date < $0 } ?? true
    }
}

nonisolated struct TrackJournalMetadata: Codable, Equatable, Sendable {
    var sessionID: UUID
    var startedAt: Date
    var endedAt: Date?
    var lastUpdatedAt: Date
    var pausedIntervals: [RecordingPauseInterval]
    /// What Stop was told to call the walk, beside `endedAt`, or the title a
    /// launch on temporary storage lists it under. Optional, because a journal
    /// from version 1.8.1 or earlier has neither, and still reads.
    var customName: String?
    var offeredTitle: String?

    /// Begins a pause at `date` unless one is open.
    mutating func openPause(at date: Date) {
        if let last = pausedIntervals.last, last.endedAt == nil { return }
        pausedIntervals.append(RecordingPauseInterval(startedAt: date, endedAt: nil))
    }

    /// Ends the last pause at `date` if it is still open.
    mutating func closeOpenPause(at date: Date) {
        guard let index = pausedIntervals.indices.last,
              pausedIntervals[index].endedAt == nil else { return }
        pausedIntervals[index].endedAt = date
    }
}

nonisolated extension TrackJournalMetadata {
    /// What the records of a journal say of its session, for one whose own
    /// metadata is lost.
    ///
    /// - A pause ended somewhere in the gap ahead of a fix marked `.resumed`.
    ///   The whole gap is taken for it, so no widget fix is merged into one.
    /// - A pause still open, a Stop and the names it was told left no record.
    ///   So the walk is paused, for the hiker to go on with or to stop, and
    ///   only from `pausedAt`, now: what the widget took since the last record
    ///   is still part of it.
    init(recovering sessionID: UUID, startedAt: Date, from records: [RecordingPoint], pausedAt: Date) {
        var pauses: [RecordingPauseInterval] = []
        var lastFixAt = startedAt
        // By time, because a widget fix merged late is behind newer ones.
        for record in records.sorted(by: { $0.timestamp < $1.timestamp }) {
            if record.flags.contains(.resumed) {
                pauses.append(RecordingPauseInterval(startedAt: lastFixAt, endedAt: record.timestamp))
            }
            lastFixAt = record.timestamp
        }
        pauses.append(RecordingPauseInterval(startedAt: pausedAt, endedAt: nil))
        self.init(sessionID: sessionID, startedAt: startedAt, lastUpdatedAt: lastFixAt, pausedIntervals: pauses)
    }
}

nonisolated struct TrackJournalSession: Equatable, Sendable {
    var metadata: TrackJournalMetadata
    var points: [RecordingPoint]
}
