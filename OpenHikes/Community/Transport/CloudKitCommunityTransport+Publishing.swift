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
import CoreLocation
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
    /// Even a name collision needs a check that this submission owns the
    /// publication. Anybody signed in may choose the name of a record they create.
    ///
    /// - Parameters:
    ///   - corrections: The fields that can differ between two attempts. The
    ///     record that is there takes them from `record`, or what a second
    ///     *Publish* corrected would never be live.
    ///   - outline: A hike's, drawn from the route that was reviewed. The lists
    ///     draw the one on the upload, so a different one is replaced before the
    ///     listing makes it public.
    func savePublication(
        _ record: CKRecord,
        of kind: CommunityUploadKind,
        submissionID: String,
        corrections: [CKRecord.FieldKey],
        outline: String? = nil
    ) async throws -> CKRecord {
        let outlineField = CommunitySchema.Submission.routeOutline
        let submission = try await fetch(
            CKRecord.ID(recordName: submissionID),
            reading: outline == nil ? [kind.smallField] : [kind.smallField, outlineField]
        )
        guard submission.recordType == kind.submissionType else { throw CommunityFailure.noLongerAvailable }
        if let outline, submission[outlineField] as? String != outline {
            submission[outlineField] = outline
            try await saveEdit(of: submission)
        }
        do {
            return try await database.save(record)
        } catch where CKError.isAlreadySaved(error, recordID: record.recordID) {
            guard let live = try await publication(
                named: record.recordID,
                of: kind,
                submissionID: submissionID,
                reading: record.allKeys()
            ) else { throw error }
            Self.logger.info("Already published by an earlier attempt: \(submissionID, privacy: .public)")
            let changed = corrections.filter { !Self.isSameValue(live[$0], record[$0]) }
            guard !changed.isEmpty else { return live }
            for key in changed { live[key] = record[key] }
            return try await database.save(live)
        }
    }

    /// Two locations of one place are not equal objects.
    private static func isSameValue(_ live: (any CKRecordValue)?, _ new: (any CKRecordValue)?) -> Bool {
        if let there = live as? CLLocation, let wanted = new as? CLLocation {
            return there.coordinate.latitude == wanted.coordinate.latitude
                && there.coordinate.longitude == wanted.coordinate.longitude
        }
        return (live as? NSObject) == (new as? NSObject)
    }

    /// The name a submission is published under, or a throw for a name no upload
    /// has: `CKRecord.ID` raises on one over CloudKit's limit.
    static func publicationID(of kind: CommunityUploadKind, submissionID: String) throws -> CKRecord.ID {
        guard CommunitySchema.isSubmissionName(submissionID) else { throw CommunityFailure.noLongerAvailable }
        return CKRecord.ID(recordName: kind.publishedName(forSubmission: submissionID))
    }

    /// Writes the fields changed on a fetched submission. `.changedKeys`, so
    /// that the others are not written back over what somebody has made of them
    /// since the fetch.
    func saveEdit(of submission: CKRecord) async throws {
        let (saved, _) = try await database.modifyRecords(
            saving: [submission],
            deleting: [],
            savePolicy: .changedKeys,
            atomically: true
        )
        if let result = saved[submission.recordID] { _ = try result.get() }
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
    /// who opens it. A read that fails stops the decline, and so does a record
    /// that is not an upload of this kind.
    @concurrent
    func decline(_ kind: CommunityUploadKind, submissionID: String) async throws {
        do {
            let id = CKRecord.ID(recordName: submissionID)
            let found = try await recordType(of: id)
            guard found == nil || found == kind.submissionType else {
                Self.logger.error("Refused to decline \(submissionID, privacy: .public): it is not an upload.")
                throw CommunityFailure.noLongerAvailable
            }
            // A name no upload has was never published either.
            if let publishedID = try? Self.publicationID(of: kind, submissionID: submissionID),
               try await publication(
                   named: publishedID,
                   of: kind,
                   submissionID: submissionID,
                   reading: [kind.backReference]
               ) != nil {
                try await deleteIfThere(publishedID)
            }
            // One delete for both records: the notice holds a `.deleteSelf`
            // reference to the submission
            // (`CloudKitCommunityTransport+Queueing.swift`), so it goes too.
            if found != nil { try await deleteIfThere(id) }
        } catch {
            throw Self.thrown(from: error, while: "declining a \(kind.submissionType)")
        }
    }

    /// The type of the record under `id`, or `nil` when the server says there is
    /// none. An error for the whole request is thrown, whatever its code.
    private func recordType(of id: CKRecord.ID) async throws -> CKRecord.RecordType? {
        switch try await database.records(for: [id], desiredKeys: [])[id] {
        case .success(let record): return record.recordType
        case .failure(let error) where (error as? CKError)?.code == .unknownItem: return nil
        case .failure(let error): throw error
        case nil: throw CKError(.internalError)
        }
    }

    /// Whether `id` names a record of `recordType`, and not one of another type.
    /// Throws `unknownItem` when it names none, as deleting it would.
    func isThere(_ id: CKRecord.ID, as recordType: CKRecord.RecordType) async throws -> Bool {
        guard let found = try await self.recordType(of: id) else { throw CKError(.unknownItem) }
        if found != recordType {
            Self.logger.error(
                """
                Left \(id.recordName, privacy: .public) alone: it is a \(found, privacy: .public), \
                not a \(recordType, privacy: .public)
                """
            )
        }
        return found == recordType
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
}
