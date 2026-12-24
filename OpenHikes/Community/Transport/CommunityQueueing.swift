//
//  CommunityQueueing.swift
//  OpenHikes
//
//  How an upload can end half done, and what each of its two saves goes
//  through.
//
//  An upload is two saves the public database will not make atomic, the
//  submission and then the notice that queues it. When only the second fails,
//  or the answer to the first is lost, the submission is out there under a name
//  nothing lists, waiting for nobody.
//
//  - **Both have an error of their own** (``CommunityQueueingFailure``,
//    ``CommunityUnansweredUpload``). A plain failure would have a retry upload
//    everything again and strand the first copy.
//  - **An unanswered submission is asked about by name before anything else**
//    (``CommunityTransporting/holdsSubmission(_:)``).
//  - **The repair is the missing notice and nothing else**
//    (``CommunityTransporting/queueForReview(submissionID:)``), now or after a
//    relaunch.
//  - **The notice is named after its submission**
//    (``CommunitySchema/Notice/recordName(forSubmission:)``), so saving it
//    again after a lost answer leaves one.
//

import CloudKit
import Foundation

/// A submission that reached the public database and not the reviewer's queue.
/// Thrown in place of a plain ``CommunityFailure`` only when the second save
/// failed, because the answer to a plain one is to send everything again.
nonisolated struct CommunityQueueingFailure: Error, Equatable, Sendable {
    /// The submission's record name, the only handle on what was uploaded.
    let submissionID: String
    /// Why the notice was not saved, as a sentence the hiker can be shown.
    let failure: CommunityFailure
}

nonisolated extension CommunityQueueingFailure: LocalizedError {
    var errorDescription: String? { failure.errorDescription }
    var recoverySuggestion: String? { failure.recoverySuggestion }
}

/// A submission whose save got no answer that says what became of it. It may be
/// in the public database, under the name its draft carries.
nonisolated struct CommunityUnansweredUpload: Error, Equatable, Sendable {
    /// Why there was no answer, as a sentence the hiker can be shown.
    let failure: CommunityFailure
}

nonisolated extension CommunityUnansweredUpload: LocalizedError {
    var errorDescription: String? { failure.errorDescription }
    var recoverySuggestion: String? { failure.recoverySuggestion }
}

/// What the error a submission's save ended in says about the record.
nonisolated enum CommunityUploadAnswer: Equatable, Sendable {
    /// The record was not saved, so sending it again makes no second copy.
    case notSaved
    /// It may have been saved.
    case unknown

    /// Anything not known to mean ``notSaved`` is ``unknown``: that costs one
    /// question when the hiker finishes sending, while the other mistake leaves
    /// a public copy nobody can find.
    init(_ error: any Error, savingUnder recordID: CKRecord.ID) {
        guard let ckError = error as? CKError else {
            self = .unknown
            return
        }
        if ckError.code == .partialFailure, let inner = ckError.partialErrorsByItemID?[recordID] {
            self.init(inner, savingUnder: recordID)
            return
        }
        self = Self.answer(for: ckError.code)
    }

    /// Every code is named, so that a new one is a warning here and has to be
    /// put on a side.
    private static func answer(for code: CKError.Code) -> Self {
        switch code {
        // The request never left, or the server read it and turned it down.
        case .accountTemporarilyUnavailable, .assetFileModified, .assetFileNotFound,
            .assetNotAvailable, .badContainer, .badDatabase, .batchRequestFailed,
            .constraintViolation, .incompatibleVersion, .invalidArguments, .limitExceeded,
            .managedAccountRestricted, .missingEntitlement, .networkUnavailable, .notAuthenticated,
            .permissionFailure, .quotaExceeded, .referenceViolation, .requestRateLimited,
            .serverRejectedRequest, .unknownItem, .userDeletedZone, .zoneBusy, .zoneNotFound:
            .notSaved
        // Lost on the way, given up on, or not about this record at all. The
        // name is made for one attempt, so *changed on the server* can only be
        // this attempt's own record, saved by a request whose answer was lost.
        case .internalError, .networkFailure, .operationCancelled, .partialFailure,
            .serverRecordChanged, .serverResponseLost, .serviceUnavailable:
            .unknown
        // Never the answer to saving one record.
        case .alreadyShared, .changeTokenExpired, .participantAlreadyInvited,
            .participantMayNeedVerification, .resultsTruncated, .tooManyParticipants:
            .unknown
        @unknown default:
            .unknown
        }
    }
}

/// The two things an upload asks CloudKit for, as a seam a suite can script. It
/// sits under ``CloudKitCommunityTransport`` so that a suite can run the real
/// `submit` and refuse only the second save.
///
/// The container is built inside each call and not held, for the reason
/// `CloudKitCommunityTransport.swift`'s header gives.
nonisolated protocol CommunityRecordWriting: Sendable {
    @concurrent
    func accountStatus() async throws -> CKAccountStatus

    @concurrent
    func save(_ record: CKRecord) async throws -> CKRecord
}

/// The public database of the app's container.
nonisolated struct CloudKitRecordWriter: CommunityRecordWriting {
    let containerIdentifier: String

    @concurrent
    func accountStatus() async throws -> CKAccountStatus {
        try await CKContainer(identifier: containerIdentifier).accountStatus()
    }

    @concurrent
    func save(_ record: CKRecord) async throws -> CKRecord {
        try await CKContainer(identifier: containerIdentifier).publicCloudDatabase.save(record)
    }
}

nonisolated extension CKAccountStatus {
    /// Why nothing can be saved under this account, as the error CloudKit has
    /// for it, or `nil` when it can. An account iCloud cannot answer for at the
    /// moment is not a signed-out one.
    var refusal: CKError? {
        switch self {
        case .available: nil
        case .noAccount, .restricted: CKError(.notAuthenticated)
        case .couldNotDetermine, .temporarilyUnavailable: CKError(.accountTemporarilyUnavailable)
        @unknown default: CKError(.accountTemporarilyUnavailable)
        }
    }
}
