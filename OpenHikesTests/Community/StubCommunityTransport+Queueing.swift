//
//  StubCommunityTransport+Queueing.swift
//  OpenHikesTests
//
//  The half of the stub that answers for an upload of either kind: the write
//  which puts it in front of a reviewer, what became of it, and a reviewer's
//  decisions about it.
//
//  One type with `StubCommunityTransport.swift`, split for length alone —
//  which is why `state` and `queueingCursor` are internal there rather than
//  private, and why this says `nonisolated` where the type does not need to:
//  the test bundle is main-actor isolated by default, and an unannotated
//  extension would make these requirements main-actor members of a type the
//  rest of the stub reaches from off the main actor.
//

import Foundation
@testable import OpenHikes
import Synchronization

nonisolated extension StubCommunityTransport {

    @concurrent
    func queueForReview(_ kind: CommunityUploadKind, submissionID: String) async throws {
        state.withLock { $0.queueAttempts[kind, default: []].append(submissionID) }
        if let failure = nextQueueingFailure() { throw failure }
    }

    @concurrent
    func publishedRecord(of kind: CommunityUploadKind, submissionID: String) async throws -> String? {
        state.withLock { $0.publicationChecks[kind, default: []].append(submissionID) }
        await beforePublicationReturns?()
        if let listingID = listingsBySubmission[submissionID] { return listingID }
        return try publicationResults[kind]?.get()
    }

    @concurrent
    func holdsSubmission(_ submissionID: String) async throws -> Bool {
        state.withLock { $0.submissionChecks.append(submissionID) }
        await beforeHoldsSubmissionReturns?()
        if goneSubmissions.contains(submissionID) { return false }
        return try holdsSubmissionResult.get()
    }

    @concurrent
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        of kind: CommunityUploadKind,
        submissionID: String,
        staging: URL
    ) async throws {
        state.withLock { $0.photoEdits.append((kind, submissionID, kept)) }
        try keepPhotosResult.get()
    }

    @concurrent
    func decline(_ kind: CommunityUploadKind, submissionID: String) async throws {
        state.withLock { $0.declined[kind, default: []].append(submissionID) }
        await beforeDeclineReturns?()
        try declineResult.get()
    }

    @concurrent
    func takeDown(
        _ kind: CommunityUploadKind,
        published publishedID: String,
        submissionID: String
    ) async throws -> CommunityTakedownOutcome {
        state.withLock { recording in
            recording.takenDown.append(.init(kind: kind, publishedID: publishedID, submissionID: submissionID))
        }
        await beforeTakeDownReturns?()
        return try takeDownResult.get()
    }

    /// The answer for the next queue write, whichever call it is made by.
    ///
    /// Shared by ``submit(_:)`` and ``submitPhotos(_:)``, which write the
    /// notice straight after an upload, and by the repair above, so one
    /// ``queueingScript`` reads as a single history of the notice writes a
    /// suite provoked.
    func nextQueueingFailure() -> CommunityFailure? {
        let index = queueingCursor.withLock { cursor in
            defer { cursor += 1 }
            return cursor
        }
        return queueingScript.indices.contains(index) ? queueingScript[index] : nil
    }
}
