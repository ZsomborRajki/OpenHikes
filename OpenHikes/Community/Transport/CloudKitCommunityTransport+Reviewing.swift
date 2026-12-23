//
//  CloudKitCommunityTransport+Reviewing.swift
//  OpenHikes
//
//  The reviewer's half of the conversation with the public database.
//
//  The whole access control is the server's: it refuses these reads and writes
//  to everybody outside the `reviewer` role. Nothing here checks for it, and
//  nothing on the device stores it.
//
//  - **A listing is saved before its notice is deleted**, and a takedown
//    deletes the listing before the submission. Either way a failure in between
//    leaves something a reviewer can finish.
//  - ``keepOnlyPhotos(_:of:staging:)`` is the one place that edits a
//    submission: the two photo fields, before any listing names the record.
//

import Algorithms
import CloudKit
import CoreLocation
import Foundation
import OpenHikesData
import os

nonisolated extension CloudKitCommunityTransport {

    @concurrent
    func detail(
        ofPending pending: CommunityPendingSubmission,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail {
        try await contents(
            of: pending.prospectiveListing,
            downloadingInto: directory
        )
    }

    /// How many entries one look at the queue shows, the oldest first. Entries
    /// a reviewer can act on, not notices (``queuePages``).
    static var queueLimit: Int { 50 }

    /// How many pages of notices one look at the queue may read.
    ///
    /// A notice whose submission is already published is left out after the
    /// server has counted it, and the delete after a publication may fail. So a
    /// page can be nothing but leftovers, and with one page alone they would
    /// hide the work behind them for good.
    static var queuePages: Int { 4 }

    @concurrent
    func reviewQueue() async throws -> CommunityReviewBatch {
        try await Self.reviewQueue(in: CloudKitReviewDatabase(containerIdentifier: containerIdentifier))
    }

    /// ``reviewQueue()`` against `database`: the public one in the app, a
    /// script in a suite.
    @concurrent
    static func reviewQueue<Database: CommunityReviewDatabase>(
        in database: Database
    ) async throws -> CommunityReviewBatch {
        let query = CKQuery(
            recordType: CommunitySchema.noticeType,
            predicate: NSPredicate(value: true)
        )
        // The server's own stamp, because a date a client wrote could jump the
        // queue. Needs `___createTime` SORTABLE.
        query.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]

        var batch = CommunityReviewBatch()
        var cursor: Database.Cursor?
        for page in 1...Self.queuePages {
            let read: (entries: CommunityReviewBatch, next: Database.Cursor?)
            do {
                read = try await queuePage(
                    of: query,
                    after: cursor,
                    slots: Self.queueLimit - batch.count,
                    in: database
                )
            } catch where page > 1 && !(error is CancellationError) {
                // The first page's failure is thrown: it answers whether this
                // account may read the queue. After it, what was found is real
                // work and is kept, except on a cancellation, or a short queue
                // would look whole.
                Self.logger.error(
                    """
                    Stopped reading the review queue after \(page - 1) pages: \
                    \(error.localizedDescription, privacy: .public)
                    """
                )
                break
            }
            batch.hikes += read.entries.hikes
            batch.photographs += read.entries.photographs
            guard let next = read.next, batch.count < Self.queueLimit else { break }
            cursor = next
        }
        return batch
    }

    /// One page of notices, as the entries a reviewer can act on, and where the
    /// next page starts.
    ///
    /// - Parameter slots: How many entries the queue still has room for, and so
    ///   how many notices this page asks for. One notice makes one entry, so
    ///   the page cannot overfill the queue.
    private static func queuePage<Database: CommunityReviewDatabase>(
        of query: CKQuery,
        after cursor: Database.Cursor?,
        slots: Int,
        in database: Database
    ) async throws -> (entries: CommunityReviewBatch, next: Database.Cursor?) {
        let notices: [CKRecord]
        let next: Database.Cursor?
        do {
            let (matches, following) = try await page(
                of: query,
                after: cursor,
                resultsLimit: slots,
                in: database
            )
            notices = matches.compactMap { try? $0.1.get() }
            next = following
        } catch {
            // A refusal is thrown, because an empty list would make a reviewer
            // with nothing to do of everybody. ``CommunityReviewQueue`` is what
            // keeps quiet about it.
            throw Self.thrown(from: error, while: "reading the review queue")
        }
        guard !notices.isEmpty else { return (CommunityReviewBatch(), next) }

        // Split before anything is fetched, because the two kinds are other
        // record types with other `desiredKeys`. A notice that names neither is
        // dropped.
        let hikeIDs = Self.referencedIDs(in: notices, field: CommunitySchema.Notice.submission)
        let photoIDs = Self.referencedIDs(
            in: notices,
            field: CommunitySchema.Notice.photoSubmission
        )
        async let hikes = pendingHikes(from: notices, ids: hikeIDs, in: database)
        async let photographs = pendingPhotos(from: notices, ids: photoIDs, in: database)
        return (CommunityReviewBatch(hikes: try await hikes, photographs: try await photographs), next)
    }

    /// The record IDs the notices point at through one of their two reference
    /// fields, each once.
    private static func referencedIDs(in notices: [CKRecord], field: String) -> [CKRecord.ID] {
        Array(notices.compactMap { ($0[field] as? CKRecord.Reference)?.recordID }.uniqued())
    }

    /// The hike half of one look at the queue.
    private static func pendingHikes(
        from notices: [CKRecord],
        ids: [CKRecord.ID],
        in database: some CommunityReviewDatabase
    ) async throws -> [CommunityPendingSubmission] {
        guard !ids.isEmpty else { return [] }
        let submissions: [CKRecord.ID: Result<CKRecord, any Error>]
        do {
            submissions = try await database.records(
                for: ids,
                // Without the two asset fields, or drawing the queue would
                // download every photograph in it. So
                // ``CommunityPendingSubmission/photoCount`` is filled in by the
                // screen that fetches them.
                desiredKeys: [
                    CommunitySchema.Submission.title,
                    CommunitySchema.Submission.authorName,
                    CommunitySchema.Submission.trackDescription,
                    CommunitySchema.Submission.hikeDate,
                    CommunitySchema.Submission.distanceMeters,
                    CommunitySchema.Submission.startLocation,
                ]
            )
        } catch {
            throw Self.thrown(from: error, while: "reading queued submissions")
        }

        let alreadyPublished = await published(
            ids,
            as: CommunitySchema.listingType,
            through: CommunitySchema.Listing.submission,
            in: database
        )
        return notices.compactMap { notice in
            Self.pending(from: notice, in: submissions, skipping: alreadyPublished)
        }
    }

    /// The contribution half of one look at the queue.
    ///
    /// One that is already published must not be offered again. Declining it
    /// would delete the submission the published set reads its photographs
    /// from, and publishing one that an earlier build published under a random
    /// name would put a second copy on the hike.
    private static func pendingPhotos(
        from notices: [CKRecord],
        ids: [CKRecord.ID],
        in database: some CommunityReviewDatabase
    ) async throws -> [CommunityPendingPhotos] {
        guard !ids.isEmpty else { return [] }
        let submissions: [CKRecord.ID: Result<CKRecord, any Error>]
        do {
            submissions = try await database.records(
                for: ids,
                // Without the assets, as above.
                desiredKeys: [
                    CommunitySchema.PhotoSubmission.listing,
                    CommunitySchema.PhotoSubmission.authorName,
                    CommunitySchema.PhotoSubmission.takenOn,
                    CommunitySchema.PhotoSubmission.location,
                ]
            )
        } catch {
            throw Self.thrown(from: error, while: "reading queued photos")
        }

        let alreadyPublished = await published(
            ids,
            as: CommunitySchema.contributionType,
            through: CommunitySchema.Contribution.photoSubmission,
            in: database
        )
        return notices.compactMap { notice in
            Self.pendingPhotos(from: notice, in: submissions, skipping: alreadyPublished)
        }
    }

    /// One contributed-photo queue entry, or `nil` for a notice there is
    /// nothing to review behind. One that does not say which hike it is for is
    /// dropped, and a missing credit or place is not.
    private static func pendingPhotos(
        from notice: CKRecord,
        in submissions: [CKRecord.ID: Result<CKRecord, any Error>],
        skipping alreadyPublished: Set<CKRecord.ID>
    ) -> CommunityPendingPhotos? {
        guard let reference = notice[CommunitySchema.Notice.photoSubmission]
            as? CKRecord.Reference,
            let record = try? submissions[reference.recordID]?.get(),
            let listingID = record[CommunitySchema.PhotoSubmission.listing] as? String,
            !listingID.isEmpty,
            // Published already (``pendingPhotos(from:ids:in:)``).
            !alreadyPublished.contains(reference.recordID)
        else { return nil }

        let location = record[CommunitySchema.PhotoSubmission.location] as? CLLocation
        return CommunityPendingPhotos(
            id: notice.recordID.recordName,
            photoSubmissionID: reference.recordID.recordName,
            listingID: listingID,
            // A stranger wrote it, and publishing copies it as it is.
            authorName: BoundedText.boundedOrEmpty(
                record[CommunitySchema.PhotoSubmission.authorName] as? String,
                to: .credit
            ),
            // Stamped by CloudKit and settable by no client. A published record
            // without one is dropped by ``ContributionRecord``, because nobody
            // could block its contributor.
            authorID: record.creatorUserRecordID?.recordName ?? "",
            takenOn: record[CommunitySchema.PhotoSubmission.takenOn] as? Date ?? .distantPast,
            photoCount: 0,
            latitude: location?.coordinate.latitude ?? 0,
            longitude: location?.coordinate.longitude ?? 0,
            noticedAt: notice.creationDate ?? .distantPast
        )
    }

    /// One queue entry, or `nil` for a notice there is nothing to review
    /// behind.
    private static func pending(
        from notice: CKRecord,
        in submissions: [CKRecord.ID: Result<CKRecord, any Error>],
        skipping alreadyPublished: Set<CKRecord.ID>
    ) -> CommunityPendingSubmission? {
        guard let reference = notice[CommunitySchema.Notice.submission] as? CKRecord.Reference,
              // The submission is gone, or could not be read. The notice stays:
              // after a failure that passes, it is the only pointer to
              // somebody's upload.
              let record = try? submissions[reference.recordID]?.get(),
              // Published already, and its notice could not be deleted then
              // (``publish(_:)``). Offered again, it could be published again.
              !alreadyPublished.contains(reference.recordID)
        else { return nil }

        return CommunityPendingSubmission(
            id: notice.recordID.recordName,
            submissionID: reference.recordID.recordName,
            // A stranger wrote it, and publishing copies it onto the listing as
            // it is.
            title: BoundedText.boundedOrEmpty(
                record[CommunitySchema.Submission.title] as? String,
                to: .title
            ),
            authorName: BoundedText.boundedOrEmpty(
                record[CommunitySchema.Submission.authorName] as? String,
                to: .credit
            ),
            // Stamped by CloudKit and settable by no client. A listing
            // published without one is invisible
            // (``CommunityListing/init(record:)``).
            authorID: record.creatorUserRecordID?.recordName ?? "",
            trackDescription: BoundedText.boundedOrEmpty(
                record[CommunitySchema.Submission.trackDescription] as? String,
                to: .notes
            ),
            hikeDate: record[CommunitySchema.Submission.hikeDate] as? Date ?? .distantPast,
            distanceMeters: record[CommunitySchema.Submission.distanceMeters] as? Double ?? 0,
            photoCount: 0,
            latitude: (record[CommunitySchema.Submission.startLocation] as? CLLocation)?
                .coordinate.latitude ?? 0,
            longitude: (record[CommunitySchema.Submission.startLocation] as? CLLocation)?
                .coordinate.longitude ?? 0,
            noticedAt: notice.creationDate ?? .distantPast
        )
    }

    /// Which of `submissionIDs` a published record of `recordType` already
    /// names through `field`, in one query. Both back-references are QUERYABLE.
    /// A submission type never is, which is why the published one is asked.
    ///
    /// A failure is logged and the queue is drawn with what may already be
    /// published. For photographs, whose screen does not say so, that is the
    /// hazard ``pendingPhotos(from:ids:in:)`` names.
    private static func published(
        _ submissionIDs: [CKRecord.ID],
        as recordType: String,
        through field: String,
        in database: some CommunityReviewDatabase
    ) async -> Set<CKRecord.ID> {
        let references = submissionIDs.map { CKRecord.Reference(recordID: $0, action: .none) }
        let query = CKQuery(
            recordType: recordType,
            predicate: NSPredicate(format: "%K IN %@", field, references)
        )
        do {
            let (matches, _) = try await database.records(
                matching: query,
                resultsLimit: Self.queueLimit
            )
            return Set(
                matches.compactMap { match in
                    (try? match.1.get())
                        .flatMap { $0[field] as? CKRecord.Reference }?
                        .recordID
                }
            )
        } catch {
            Self.logger.error(
                """
                Could not check the review queue against published \(recordType, privacy: .public) \
                records: \(error.localizedDescription, privacy: .public)
                """
            )
            return []
        }
    }

    /// The rewritten pins file's name, inside the review screen's own
    /// directory. Not the name ``CloudKitCommunityTransport/stage(_:)`` uploads
    /// under.
    static var reviewedPinsFilename: String { "reviewedPhotoPins.json" }

    @concurrent
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        of pending: CommunityPendingSubmission,
        staging: URL
    ) async throws {
        try await rewritePhotos(
            of: CKRecord.ID(recordName: pending.submissionID),
            keeping: kept,
            cheapKey: CommunitySchema.Submission.title,
            photosField: CommunitySchema.Submission.photos,
            pinsField: CommunitySchema.Submission.photoPins,
            staging: staging
        )
    }

    @concurrent
    func publish(_ pending: CommunityPendingSubmission) async throws -> CommunityListing {
        try await Self.publish(pending, in: CloudKitReviewDatabase(containerIdentifier: containerIdentifier))
    }

    /// ``publish(_:)`` against `database`: the public one in the app, a script
    /// in a suite.
    @concurrent
    static func publish(
        _ pending: CommunityPendingSubmission,
        in database: some CommunityReviewDatabase
    ) async throws -> CommunityListing {
        let record = CKRecord(
            recordType: CommunitySchema.listingType,
            recordID: CKRecord.ID(
                recordName: CommunitySchema.Listing.recordName(forSubmission: pending.submissionID)
            )
        )
        record[CommunitySchema.Listing.submission] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: pending.submissionID),
            // `.none`: deleting a submission must not sweep its listing away,
            // or ``takeDown(_:)`` would have no order.
            action: .none
        )
        record[CommunitySchema.Listing.title] = pending.title
        record[CommunitySchema.Listing.authorName] = pending.authorName
        record[CommunitySchema.Listing.authorID] = pending.authorID
        record[CommunitySchema.Listing.hikeDate] = pending.hikeDate
        record[CommunitySchema.Listing.distanceMeters] = pending.distanceMeters
        record[CommunitySchema.Listing.photoCount] = Int64(pending.photoCount)
        record[CommunitySchema.Listing.location] = CLLocation(
            latitude: pending.latitude,
            longitude: pending.longitude
        )
        // When the hike became visible, which a search by name sorts by.
        record[CommunitySchema.Listing.publishedAt] = Date()

        let saved: CKRecord
        do {
            saved = try await savePublication(
                record,
                of: pending.submissionID,
                through: CommunitySchema.Listing.submission,
                corrections: [CommunitySchema.Listing.title, CommunitySchema.Listing.photoCount],
                in: database
            )
        } catch {
            throw Self.thrown(from: error, while: "publishing a hike")
        }

        // Read back as the browse path reads it: a listing that cannot be read
        // is published and invisible, and the reviewer should hear so here.
        guard let listing = CommunityListing(record: saved) else {
            throw CommunityFailure.unavailable(
                String(localized: "The hike was published but the listing came back unreadable.")
            )
        }

        // The hike is live, so a failure from here on is not a failed
        // publication. It leaves a notice that ``reviewQueue()`` filters out.
        do {
            _ = try await database.deleteRecord(withID: CKRecord.ID(recordName: pending.id))
        } catch {
            Self.logger.error(
                """
                Published a hike but could not clear its queue entry \
                \(pending.id, privacy: .public): \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }
        return listing
    }

    @concurrent
    func decline(_ pending: CommunityPendingSubmission) async throws {
        try await Self.decline(pending, in: CloudKitReviewDatabase(containerIdentifier: containerIdentifier))
    }

    /// ``decline(_:)`` against `database`: the public one in the app, a script
    /// in a suite.
    @concurrent
    static func decline(
        _ pending: CommunityPendingSubmission,
        in database: some CommunityReviewDatabase
    ) async throws {
        do {
            try await deleteDeclined(
                pending.submissionID,
                publishedAs: CommunitySchema.Listing.recordName(forSubmission: pending.submissionID),
                ofType: CommunitySchema.listingType,
                through: CommunitySchema.Listing.submission,
                in: database
            )
        } catch {
            throw Self.thrown(from: error, while: "declining a submission")
        }
    }

    @concurrent
    func takeDown(_ listing: CommunityListing) async throws -> CommunityTakedownOutcome {
        // Taken here, so that the closure does not capture this struct.
        let publicDatabase = database
        return try await Self.takeDown(listing, deleting: { id in
            _ = try await publicDatabase.deleteRecord(withID: id)
        })
    }

    /// ``takeDown(_:)`` with the delete passed in, which is what a suite calls.
    static func takeDown(
        _ listing: CommunityListing,
        deleting delete: (CKRecord.ID) async throws -> Void
    ) async throws -> CommunityTakedownOutcome {
        try await takeDown(
            published: listing.id,
            submission: listing.submissionID,
            describing: "a hike",
            deleting: delete
        )
    }

    /// Deletes a published record and then the submission behind it, for a hike
    /// and for photographs.
    ///
    /// In that order, because a failure in between has to leave a submission
    /// nobody can find, never a published record that opens on nothing.
    /// Repeatable: a record already gone counts as deleted, so a second try
    /// reaches the submission the first could not delete.
    ///
    /// - Parameters:
    ///   - submissionID: `nil` for a listing with no submission, whose
    ///     unlisting is the whole takedown.
    ///   - what: What is being taken down, for the log alone.
    ///   - delete: The public database's delete in the app, a script in a
    ///     suite.
    static func takeDown(
        published publishedID: String,
        submission submissionID: String?,
        describing what: String,
        deleting delete: (CKRecord.ID) async throws -> Void
    ) async throws -> CommunityTakedownOutcome {
        do {
            try await delete(CKRecord.ID(recordName: publishedID))
        } catch let error where Self.isAlreadyGone(error) {
            Self.logger.info(
                """
                Taking \(what, privacy: .public) down: \(publishedID, privacy: .public) \
                was already unlisted; deleting its submission
                """
            )
        } catch {
            // Nothing has been removed, so the whole takedown failed.
            throw Self.thrown(from: error, while: "taking \(what) down")
        }
        guard let submissionID else { return .complete }
        do {
            try await delete(CKRecord.ID(recordName: submissionID))
        } catch let error where Self.isAlreadyGone(error) {
            Self.logger.info(
                """
                Taking \(what, privacy: .public) down: submission \
                \(submissionID, privacy: .public) was already deleted
                """
            )
        } catch {
            Self.logger.error(
                """
                Unlisted \(what, privacy: .public) but could not delete the submission \
                \(submissionID, privacy: .public): \
                \(error.localizedDescription, privacy: .public)
                """
            )
            // Reported rather than thrown, a cancellation included: it is
            // unlisted for everybody, and a throw would say it is not.
            return .unlisted(
                cleanupFailure: Self.failure(from: error, while: "deleting the submission behind \(what)")
            )
        }
        return .complete
    }
}
