//
//  HikeRecorder+JournalWrites.swift
//  OpenHikes
//
//  A write the journal could not make, with the storage full for a moment or
//  for the rest of the walk. The recording goes on: the journal keeps what it
//  could not write and makes it with the next write (``TrackJournal/flush()``),
//  a retry if no fix comes sooner, and the recording screen says so until one
//  lands. Only a Start whose journal cannot be made and a Stop that cannot
//  finish one fail.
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

    /// Asked of the journal after every write: one that lands has made every
    /// earlier write that was owed.
    func readJournalWriteFailure() async {
        let earlier = journalWriteFailure
        journalWriteFailure = await journal?.writeFailure
        // What the widget was told meanwhile may not have been written either,
        // and it would show a pause or a resume late by a whole interval.
        if earlier != nil, journalWriteFailure == nil {
            publishSharedRecordingSnapshot(force: true)
        }
    }

    /// Makes a write that failed once more after ``journalRetryDelay``: the fix
    /// it was for can be the last for a long while, and the app can be ended
    /// meanwhile. Once and not until it lands, or a disk that stays full would
    /// be asked for the rest of the walk.
    func retryFailedJournalWrite() {
        guard journalWriteFailure != nil, journalRetryTask == nil else { return }
        let delay = journalRetryDelay
        journalRetryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self else { return }
            journalRetryTask = nil
            // Nothing is owed once another write has landed or the walk has
            // ended.
            guard journalWriteFailure != nil else { return }
            enqueueJournalOperation { journal in
                try await journal.flush()
            }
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
