//
//  CloudKitCommunityTransport+Queueing.swift
//  OpenHikes
//
//  The write that puts an uploaded submission in front of a reviewer, for both
//  kinds of upload. How the two saves of an upload fit together is in
//  `CommunityQueueing.swift`.
//

import CloudKit
import Foundation
import os

nonisolated extension CloudKitCommunityTransport {

    /// The seam for a suite: a transport whose two saves go through `writer`
    /// and not the public database. The queries still read ``database``, so a
    /// suite may call only ``submit(_:)``, ``submitPhotos(_:)`` and the two
    /// queue writes.
    init(writer: any CommunityRecordWriting) {
        containerIdentifier = CloudSyncCoordinator.containerIdentifier
        self.writer = writer
    }

    /// Saves a submission and returns its name. A failure that leaves open
    /// whether the record is there is a ``CommunityUnansweredUpload``, a
    /// cancellation once the save has begun included.
    @concurrent
    func saveSubmission(_ record: CKRecord, while reason: String) async throws -> String {
        do {
            return try await writer.save(record).recordID.recordName
        } catch {
            let failure = Self.hikerWriteFailure(from: error, while: reason)
            switch CommunityUploadAnswer(error, savingUnder: record.recordID) {
            case .notSaved: throw failure
            case .unknown: throw CommunityUnansweredUpload(failure: failure)
            }
        }
    }

    /// Queues a submission this call has just uploaded, through the same call a
    /// repair makes. A failure carries the submission's name, which the caller
    /// has not been handed yet.
    @concurrent
    func queueUploaded(
        _ submissionID: String,
        through queue: @concurrent (_ submissionID: String) async throws -> Void
    ) async throws {
        do {
            try await queue(submissionID)
        } catch {
            throw CommunityQueueingFailure(submissionID: submissionID, failure: CommunityFailure(error))
        }
    }

    /// Puts an uploaded hike submission in the reviewer's queue: one save, and
    /// nothing that was uploaded is touched.
    ///
    /// Its failure is thrown and not only logged, because nothing lists
    /// submissions: one that is not queued is never seen, while the hiker has
    /// been told it was sent. Repeatable
    /// (``saveNotice(forSubmission:through:while:)``).
    @concurrent
    func queueForReview(submissionID: String) async throws {
        try await saveNotice(
            forSubmission: submissionID,
            through: CommunitySchema.Notice.submission,
            while: "queueing a hike for review"
        )
    }

    /// Puts an uploaded set of contributed photographs in the reviewer's queue:
    /// the same notice type, with the other reference set.
    @concurrent
    func queuePhotosForReview(submissionID: String) async throws {
        try await saveNotice(
            forSubmission: submissionID,
            through: CommunitySchema.Notice.photoSubmission,
            while: "queueing photos for review"
        )
    }

    /// Saves the notice for one submission, treating one that is already there
    /// as done.
    ///
    /// The notice is named after its submission, so a second save, after an
    /// answer that never arrived, collides with the first. CloudKit is taken to
    /// report that as `serverRecordChanged`, which this reads as *queued*.
    ///
    /// **That reading is an assumption nothing here can check**, because an
    /// author cannot read a notice back. If the server answers a permission
    /// failure instead, a retry reports a failure for a notice that is queued,
    /// which uploads nothing and queues nothing twice. `permissionFailure` is
    /// never read as success: a create grant that was lost would then look like
    /// a working queue.
    ///
    /// The record name goes into the log when the save fails, because a notice
    /// can be written by hand from it.
    private func saveNotice(
        forSubmission submissionID: String,
        through field: String,
        while reason: String
    ) async throws {
        let noticeID = CKRecord.ID(
            recordName: CommunitySchema.Notice.recordName(forSubmission: submissionID)
        )
        let notice = CKRecord(recordType: CommunitySchema.noticeType, recordID: noticeID)
        notice[field] = CKRecord.Reference(
            // `.deleteSelf`, so that deleting a submission takes its notice
            // with it, on the server and with no second request to fail.
            recordID: CKRecord.ID(recordName: submissionID),
            action: .deleteSelf
        )
        do {
            _ = try await writer.save(notice)
        } catch where Self.isAlreadySaved(error, recordID: noticeID) {
            Self.logger.info(
                "The notice for a submission was already saved: \(submissionID, privacy: .private)"
            )
        } catch {
            Self.logger.error(
                """
                Uploaded a submission but could not queue it for review. \
                The app offers to finish sending it; if that device is lost it \
                can be queued by hand from this name: \(submissionID, privacy: .public)
                """
            )
            let failure = Self.hikerWriteFailure(from: error, while: reason)
            // The submission is all that a notice refers to.
            throw failure == .noLongerAvailable ? CommunityFailure.uploadGone : failure
        }
    }

    /// ``failure(from:while:)`` for a hiker's own upload. A refused one is not
    /// ``CommunityFailure/notPermitted``, whose words are about reviewing: a
    /// hiker would be told they lack a role they never needed. It is the *try
    /// again* every other refusal is.
    static func hikerWriteFailure(from error: any Error, while reason: String) -> CommunityFailure {
        let mapped = Self.failure(from: error, while: reason)
        guard mapped == .notPermitted else { return mapped }
        return .unavailable(error.localizedDescription)
    }
}
