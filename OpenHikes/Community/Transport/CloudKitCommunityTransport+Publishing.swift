//
//  CloudKitCommunityTransport+Publishing.swift
//  OpenHikes
//
//  How a publication stays one record, for a hike and for contributed
//  photographs alike.
//
//  A save whose answer was lost has usually happened, and the reviewer presses
//  a button again. So a published record is named after its submission: a
//  second *Publish* collides with the first record, and *Decline* can find a
//  publication nobody was told about.
//
//  Earlier builds published under random names, so finding nothing under the
//  derived one does not mean a submission is unpublished. Only its
//  back-reference answers that.
//

import CloudKit
import Foundation
import os

nonisolated extension CloudKitCommunityTransport {

    /// Saves a publication, or finds the one an earlier attempt made.
    ///
    /// The submission is asked for first, because a publication without one
    /// opens for nobody. Nothing is saved when another reviewer has deleted it,
    /// or when the question fails. A delete between the question and the save
    /// goes unseen, and leaves a publication to take down.
    ///
    /// That CloudKit answers `serverRecordChanged` for a taken name is assumed
    /// (``isAlreadySaved(_:recordID:)``). Any other answer is thrown, a
    /// permission failure included, so the worst a different one costs is a
    /// publication reported as failed when it is live. A collision with a
    /// record that is not this submission's publication is thrown too: anybody
    /// signed in may choose the name of a record they create.
    ///
    /// - Parameter corrections: The fields a reviewer can have changed between
    ///   two attempts. The record that is there takes them from `record`, or
    ///   what a second *Publish* corrected would never be live.
    func savePublication(
        _ record: CKRecord,
        of kind: CommunityUploadKind,
        submissionID: String,
        corrections: [CKRecord.FieldKey]
    ) async throws -> CKRecord {
        _ = try await fetch(CKRecord.ID(recordName: submissionID), reading: [kind.smallField])
        do {
            return try await database.save(record)
        } catch where Self.isAlreadySaved(error, recordID: record.recordID) {
            guard let live = try await publication(
                named: record.recordID,
                of: kind,
                submissionID: submissionID,
                reading: record.allKeys()
            ) else { throw error }
            Self.logger.info("Already published by an earlier attempt: \(submissionID, privacy: .public)")
            let changed = corrections.filter { (live[$0] as? NSObject) != (record[$0] as? NSObject) }
            guard !changed.isEmpty else { return live }
            for key in changed { live[key] = record[key] }
            return try await database.save(live)
        }
    }

    /// Deletes the queue entry of a submission that has just been published.
    /// The publication is live, so a failure here is not a failed one: it leaves
    /// a notice that ``reviewQueue()`` filters out.
    func clearNotice(_ noticeID: String, of kind: CommunityUploadKind) async {
        do {
            _ = try await database.deleteRecord(withID: CKRecord.ID(recordName: noticeID))
        } catch {
            Self.logger.error(
                """
                Published a \(kind.publishedType, privacy: .public) but could not clear the queue entry \
                \(noticeID, privacy: .public): \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }
    }

    /// The publication goes first, because an attempt with a lost answer may
    /// have left one, and a listing whose submission is gone fails for everybody
    /// who opens it. A read that fails stops the decline.
    @concurrent
    func decline(_ kind: CommunityUploadKind, submissionID: String) async throws {
        do {
            let publishedID = CKRecord.ID(recordName: kind.publishedName(forSubmission: submissionID))
            let live = try await publication(
                named: publishedID,
                of: kind,
                submissionID: submissionID,
                reading: [kind.backReference]
            )
            if live != nil { try await deleteIfThere(publishedID) }
            // One delete for both records: the notice holds a `.deleteSelf`
            // reference to the submission
            // (`CloudKitCommunityTransport+Queueing.swift`), so it goes too.
            try await deleteIfThere(CKRecord.ID(recordName: submissionID))
        } catch {
            throw Self.thrown(from: error, while: "declining a \(kind.submissionType)")
        }
    }

    private func deleteIfThere(_ id: CKRecord.ID) async throws {
        do {
            _ = try await database.deleteRecord(withID: id)
        } catch where Self.isAlreadyGone(error) {
            Self.logger.info("Declining: \(id.recordName, privacy: .public) was already deleted")
        }
    }

    /// Whether a submission of this hiker's has been published yet. No
    /// exclusion set: a hiker who has blocked themselves still wants to know.
    ///
    /// CloudKit matches a reference field only against a reference.
    @concurrent
    func publishedRecord(of kind: CommunityUploadKind, submissionID: String) async throws -> String? {
        let reference = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: submissionID),
            action: .none
        )
        let query = CKQuery(
            recordType: kind.publishedType,
            predicate: NSPredicate(format: "%K == %@", kind.backReference, reference)
        )
        do {
            let (matches, _) = try await database.records(matching: query, resultsLimit: 1)
            guard let record = try matches.first?.1.get() else { return nil }
            // A listing that cannot be read is in nobody's list, so its hike is
            // not said to be published.
            if kind == .route, CommunityListing(record: record) == nil { return nil }
            return record.recordID.recordName
        } catch {
            throw Self.thrown(from: error, while: "checking for a published \(kind.publishedType)")
        }
    }

    /// The record under `id`, if it is the publication of `submissionID`, and
    /// `nil` when there is none or it is something else.
    private func publication(
        named id: CKRecord.ID,
        of kind: CommunityUploadKind,
        submissionID: String,
        reading keys: [CKRecord.FieldKey]
    ) async throws -> CKRecord? {
        let record: CKRecord
        do {
            record = try await fetch(id, reading: keys)
        } catch where Self.isAlreadyGone(error) {
            return nil
        }
        guard record.recordType == kind.publishedType,
              let reference = record[kind.backReference] as? CKRecord.Reference,
              reference.recordID.recordName == submissionID
        else { return nil }
        return record
    }

    /// One record by its name, with `keys` alone. Left out of CloudKit's
    /// answer, it is not known to be gone, so that is a failure of its own.
    private func fetch(_ id: CKRecord.ID, reading keys: [CKRecord.FieldKey]) async throws -> CKRecord {
        guard let result = try await database.records(for: [id], desiredKeys: keys)[id] else {
            throw CKError(.internalError)
        }
        return try result.get()
    }

    /// By record name and never a query, which can lag behind a save. The two
    /// names a publication takes are asked for as well, so that a published
    /// record standing without its submission is not read as nothing.
    ///
    /// Only a record's own `unknownItem` counts as *not there*. An error for the
    /// whole request is no answer, whatever its code.
    @concurrent
    func holdsSubmission(_ submissionID: String) async throws -> Bool {
        let ids = [
            submissionID,
            CommunitySchema.Listing.recordName(forSubmission: submissionID),
            CommunitySchema.Contribution.recordName(forSubmission: submissionID),
        ].map { CKRecord.ID(recordName: $0) }
        do {
            let results = try await database.records(for: ids, desiredKeys: [])
            var unanswered: (any Error)?
            for id in ids {
                switch results[id] {
                case .success:
                    return true
                case .failure(let error) where (error as? CKError)?.code == .unknownItem:
                    continue
                case .failure(let error):
                    unanswered = error
                case nil:
                    unanswered = CKError(.internalError)
                }
            }
            if let unanswered { throw unanswered }
            return false
        } catch {
            throw Self.thrown(from: error, while: "checking whether an upload is still there")
        }
    }

    /// Whether a failed save of a new record means one of its name is already
    /// there.
    ///
    /// That a save with no change tag is then answered with
    /// `serverRecordChanged` is assumed and not yet observed (*Rules that hold
    /// it up* in `AGENTS.md`). It is read directly and inside a
    /// `partialFailure`.
    static func isAlreadySaved(_ error: any Error, recordID: CKRecord.ID) -> Bool {
        guard let ckError = error as? CKError else { return false }
        switch ckError.code {
        case .serverRecordChanged:
            return true
        case .partialFailure:
            let inner = ckError.partialErrorsByItemID?[recordID] as? CKError
            return inner?.code == .serverRecordChanged
        default:
            return false
        }
    }
}
