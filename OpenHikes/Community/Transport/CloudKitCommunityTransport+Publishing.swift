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
    /// That CloudKit answers `serverRecordChanged` for a taken name is assumed
    /// (``isAlreadySaved(_:recordID:)``). Any other answer is thrown, a
    /// permission failure included, so the worst a different one costs is a
    /// publication reported as failed when it is live. A collision with a
    /// record that is not this submission's publication is thrown too: anybody
    /// signed in may choose the name of a record they create.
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
    /// an attempt with a lost answer may have left: a listing whose submission
    /// is gone fails for everybody who opens it. A read that fails stops the
    /// decline.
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
        // One delete for both records: the notice holds a `.deleteSelf`
        // reference to the submission
        // (`CloudKitCommunityTransport+Queueing.swift`), so it goes too.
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

    @concurrent
    func holdsSubmission(_ submissionID: String) async throws -> Bool {
        try await Self.holdsSubmission(
            submissionID,
            in: CloudKitReviewDatabase(containerIdentifier: containerIdentifier)
        )
    }

    /// ``holdsSubmission(_:)`` against `database`: the public one in the app, a
    /// script in a suite.
    ///
    /// By record name and never a query, which can lag behind a save. The two
    /// names a publication takes are asked for as well, so that a published
    /// record standing without its submission is not read as nothing.
    ///
    /// Only a record's own `unknownItem` counts as *not there*. An error for the
    /// whole request is no answer, whatever its code.
    @concurrent
    static func holdsSubmission(
        _ submissionID: String,
        in database: some CommunityReviewDatabase
    ) async throws -> Bool {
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
