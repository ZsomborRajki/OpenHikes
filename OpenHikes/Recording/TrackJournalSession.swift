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

    /// Ends the last pause at `date` if it is still open.
    mutating func closeOpenPause(at date: Date) {
        guard let index = pausedIntervals.indices.last,
              pausedIntervals[index].endedAt == nil else { return }
        pausedIntervals[index].endedAt = date
    }
}

nonisolated struct TrackJournalSession: Equatable, Sendable {
    var metadata: TrackJournalMetadata
    var points: [RecordingPoint]
}
