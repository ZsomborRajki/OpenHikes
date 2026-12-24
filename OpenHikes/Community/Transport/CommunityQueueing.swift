//
//  CommunityQueueing.swift
//  OpenHikes
//
//  The second half of an upload: the write that tells a reviewer it exists.
//
//  An upload is two saves the public database will not make atomic, the
//  submission and then the notice that queues it. When only the second fails,
//  the submission is out there under a name nothing lists, waiting for nobody.
//
//  - **The failure carries the submission's name**
//    (``CommunityQueueingFailure``), the one thing the caller cannot get back.
//    A plain failure would have a retry upload everything again and strand the
//    first copy.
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
