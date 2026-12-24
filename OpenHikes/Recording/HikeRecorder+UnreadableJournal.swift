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
        let readSession = sessionID
        // Whatever the attempt had read, and a failure it met on the way.
        resetSession()
        endRecordingActivity(.abandoned)
        // Only a journal that was read says which draft is its own, claimed by
        // this phone or not.
        currentHike = readSession.flatMap { try? recordingDraft(sessionID: $0) }
            ?? (try? ownedRecordingDrafts().first)
        phase = .unreadableJournal()
    }

    /// Reads an unreadable journal again, and does nothing in any other phase.
    /// ``settleAutomaticRecovery()`` waits for the answer.
    ///
    /// Never on temporary storage, which a launch before the first unlock has
    /// too: a walk taken up there is gone with the launch, and its journal with
    /// it. The next launch reads it.
    func retryRecovery() {
        guard isJournalUnreadable, storageIsDurable, !isDiscarding else { return }
        phase = .recovering
        automaticRecoveryTask = Task { [weak self] in
            await self?.recoverOpenSession()
        }
    }

    /// ``discard()`` for a recording with no session: its draft is the one
    /// ``holdUnreadableJournal(_:)`` found.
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
        let draftID = currentHike?.id
        currentHike = nil
        do {
            try deleteRecordingHike(sessionID: draftID)
        } catch {
            fail(error, endLocationUpdates: false)
            return
        }
        await cleanUpMissingSession()
    }
}
