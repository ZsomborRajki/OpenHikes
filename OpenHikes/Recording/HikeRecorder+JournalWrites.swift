//
//  HikeRecorder+JournalWrites.swift
//  OpenHikes
//
//  A write the journal could not make, with the storage full for a moment or
//  for the rest of the walk. The recording goes on: the journal keeps what it
//  could not write and makes it with the next write (``TrackJournal/flush()``),
//  and the recording screen says so until one lands. Only a Start whose
//  journal cannot be made and a Stop that cannot finish one fail.
//

import Foundation
import os

extension HikeRecorder {
    /// Makes one write to the journal, and answers whether it landed.
    @discardableResult nonisolated static func write(
        to journal: TrackJournal,
        _ change: @Sendable (TrackJournal) async throws -> Void
    ) async -> Bool {
        do {
            try await change(journal)
            return true
        } catch {
            logger.error("The journal was not written: \(error.publicLogText, privacy: .public)")
            return false
        }
    }

    /// Asked of the journal after every write, because only it knows whether
    /// an earlier one is still owed: a fix can wait there without a write.
    func readJournalWriteFailure() async {
        let earlier = journalWriteFailure
        journalWriteFailure = await journal?.writeFailure
        // What the widget was told meanwhile may not have been written either,
        // and it would show a pause or a resume late by a whole interval.
        if earlier != nil, journalWriteFailure == nil {
            publishSharedRecordingSnapshot(force: true)
        }
    }

    /// What the recording screen says while part of the walk is in memory
    /// alone, or `nil` while the journal has all of it.
    var storageNotice: String? {
        switch journalWriteFailure {
        case .storageFull: String(
            localized: """
                Your device’s storage is full. Free up space and don’t quit OpenHikes, \
                or part of this recording will be lost.
                """
        )
        case .other: String(
            localized: """
                This recording can’t be written to your device right now. Don’t quit OpenHikes, \
                or part of it will be lost.
                """
        )
        case nil: nil
        }
    }
}
