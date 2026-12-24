//
//  HikeRecorder+UnreadableJournal.swift
//  OpenHikes
//
//  An interrupted recording whose journal is on disk and could not be read:
//  before the first unlock after a restart, say, or with the disk full. A Start
//  would delete it, its draft and the draft's photographs, so none is taken
//  until the journal reads or the hiker discards it.
//

import Foundation
import OpenHikesData
import os

extension HikeRecorder {
    var isJournalUnreadable: Bool {
        if case .unreadableJournal = phase { return true }
        return false
    }

    /// Keeps an interrupted recording that a recovery could not take up. What
    /// the widget holds of it is left alone, because a later read merges that.
    func holdUnreadableJournal(_ error: any Error) {
        Self.logger.error(
            "An interrupted recording could not be read back: \(error.localizedDescription, privacy: .public)"
        )
        // Whatever the attempt had read, and a failure it met on the way.
        resetSession()
        endRecordingActivity(.abandoned)
        // The journal says which hike is its draft, and cannot be asked.
        currentHike = try? ownedRecordingDrafts().first
        phase = .unreadableJournal()
    }

    /// Reads an unreadable journal again, and does nothing in any other phase.
    /// ``settleAutomaticRecovery()`` waits for the answer.
    func retryRecovery() {
        guard isJournalUnreadable, !isDiscarding else { return }
        phase = .recovering
        automaticRecoveryTask = Task { [weak self] in
            await self?.recoverOpenSession()
        }
    }

    /// ``discard()`` for a recording nothing is known about: by the draft this
    /// phone owns, because there is no session to name it.
    func discardUnreadableJournal() async {
        guard let journal, !isDiscarding else { return }
        isDiscarding = true
        defer { isDiscarding = false }
        do {
            try await journal.discard()
        } catch {
            Self.logger.error(
                "An unreadable recording could not be discarded: \(error.localizedDescription, privacy: .public)"
            )
            phase = .unreadableJournal(discardRefused: true)
            return
        }
        await cleanUpMissingSession()
    }
}
