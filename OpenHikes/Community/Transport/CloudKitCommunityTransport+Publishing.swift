//
//  CloudKitCommunityTransport+Publishing.swift
//  OpenHikes
//
//  How a publication stays one record, for a hike and for contributed
//  photographs alike.
//
//  A save whose answer was lost has usually happened, and the reviewer whose
//  screen says it failed presses a button again. So a published record is
//  named after its submission, as the queue's notice is: a second *Publish*
//  collides with the first record instead of adding one, and *Decline* can
//  find a publication nobody was told about.
//
//  Listings and contributions published by earlier builds carry random names,
//  so finding nothing under the derived one does not mean a submission is
//  unpublished. Its back-reference is what answers that for both kinds.
//

import CloudKit
import Foundation
import os

nonisolated extension CloudKitCommunityTransport {

    /// Saves a publication, or finds the one an earlier attempt made.
    ///
    /// That CloudKit answers `serverRecordChanged` for a taken name is
    /// assumed, as it is for a notice (``isAlreadySaved(_:recordID:)``). Any
    /// other answer is thrown, a permission failure included, so the worst a
    /// different one costs is a publication reported as failed when it is
    /// live. So is a collision with a record that is not this submission's
    /// publication: anybody signed in may choose the name of a record they
    /// create.
    ///
    /// - Parameters:
    ///   - field: The reference to the submission.
    ///   - corrections: The fields a reviewer can have changed between two
    ///     attempts. The record that is there takes them from `record`, or the
    ///     second *Publish* would report a title that is not the live one.
    static func savePublication(
        _ record: CKRecord,
        of submissionID: String,
        through field: CKRecord.FieldKey,
        corrections: [CKRecord.FieldKey],
        in database: some CommunityReviewDatabase
    ) async throws -> CKRecord {
        do {
            return try await database.save(record)
        } catch where isAlreadySaved(error, recordID: record.recordID) {
            guard let live = try await publication(
                named: record.recordID,
                ofType: record.recordType,
                of: submissionID,
                through: field,
                reading: record.allKeys(),
                in: database
            ) else { throw error }
            logger.info("Already published by an earlier attempt: \(submissionID, privacy: .public)")
            let changed = corrections.filter { (live[$0] as? NSObject) != (record[$0] as? NSObject) }
            guard !changed.isEmpty else { return live }
            for key in changed { live[key] = record[key] }
            return try await database.save(live)
        }
    }

    /// Deletes a submission a reviewer turned down, and first the publication
    /// an attempt with a lost answer may have left.
    ///
    /// In that order for ``takeDown(_:)``'s reason: a listing whose submission
    /// is gone stays on the map and fails for everybody who opens it. A read
    /// that fails stops the decline, because it leaves that undecided.
    static func deleteDeclined(
        _ submissionID: String,
        publishedAs name: String,
        ofType recordType: CKRecord.RecordType,
        through field: CKRecord.FieldKey,
        in database: some CommunityReviewDatabase
    ) async throws {
        let publishedID = CKRecord.ID(recordName: name)
        let live = try await publication(
            named: publishedID,
            ofType: recordType,
            of: submissionID,
            through: field,
            reading: [field],
            in: database
        )
        if live != nil {
            do {
                _ = try await database.deleteRecord(withID: publishedID)
            } catch where isAlreadyGone(error) {
                logger.info("Already unlisted: \(name, privacy: .public)")
            }
        }
        // One delete for both remaining records. The notice holds a
        // `.deleteSelf` reference to the submission — see ``submit(_:)`` — so
        // removing the submission removes the queue entry with it,
        // server-side. A second request would be a second thing to fail and
        // would leave, on failing, exactly the orphan this cannot produce.
        _ = try await database.deleteRecord(withID: CKRecord.ID(recordName: submissionID))
    }

    /// The record under `id`, if it is the publication of `submissionID`, and
    /// `nil` when there is none or it is something else.
    private static func publication(
        named id: CKRecord.ID,
        ofType recordType: CKRecord.RecordType,
        of submissionID: String,
        through field: CKRecord.FieldKey,
        reading keys: [CKRecord.FieldKey],
        in database: some CommunityReviewDatabase
    ) async throws -> CKRecord? {
        let record: CKRecord
        do {
            guard let result = try await database.records(for: [id], desiredKeys: keys)[id] else { return nil }
            record = try result.get()
        } catch where isAlreadyGone(error) {
            return nil
        }
        guard record.recordType == recordType,
              let reference = record[field] as? CKRecord.Reference,
              reference.recordID.recordName == submissionID
        else { return nil }
        return record
    }

    /// Whether a failed save of a new record means one of its name is already
    /// there.
    ///
    /// `serverRecordChanged` is what CloudKit answers when a record is saved
    /// as new and a record of that name exists. A save of one record is
    /// normally reported as that error directly, and a batch wraps it in a
    /// `partialFailure` keyed by the record — both are read the same way.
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
