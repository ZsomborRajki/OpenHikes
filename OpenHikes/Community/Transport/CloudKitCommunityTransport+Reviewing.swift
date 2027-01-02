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
//  - **A review acts on uploads alone.** The type of the record a notice names
//    is checked as the queue is read, and again before each write or delete.
//  - ``keepOnlyPhotos(_:of:submissionID:staging:)`` and ``publish(_:reviewed:)``
//    are the two places that edit a submission: its photographs and its outline,
//    before any listing names the record.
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
        var detail = try await contents(
            of: pending.prospectiveListing,
            downloadingInto: directory
        )
        // What ``publish(_:reviewed:)`` lists it as, so that the reviewer reads
        // the figure a row will show.
        detail.listing.distanceMeters = detail.route.lengthMeters
        if let start = detail.route.first {
            detail.listing.latitude = start.latitude
            detail.listing.longitude = start.longitude
        }
        return detail
    }

    /// How many entries one look at the queue shows, the oldest first. Entries
    /// a reviewer can act on, not notices (``queuePages``).
    static var queueLimit: Int { 50 }

    /// How many pages that brought an entry one look at the queue may read.
    ///
    /// A notice with nothing to review is left out after the server has counted
    /// it, and only the server's own cascade or a publication deletes one. So a
    /// page can be nothing but leftovers, and counted here they would hide the
    /// work behind them for good.
    static var queuePages: Int { 4 }

    /// How many pages one look may read in all, whatever they held. A look that
    /// stops here says so (``CommunityReviewBatch/mayHaveMore``).
    static var queuePageCeiling: Int { 20 }

    @concurrent
    func reviewQueue() async throws -> CommunityReviewBatch {
        try await reviewQueue(in: database)
    }

    /// ``reviewQueue()``, with its ``database`` opened, because the loop holds
    /// on to a page's cursor.
    private func reviewQueue<Database: CommunityDatabase>(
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
        var pagesWithWork = 0
        var hasLeftRowsOut = false
        for page in 1...Self.queuePageCeiling {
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
                batch.mayHaveMore = true
                break
            }
            let found = batch.count
            batch.add(read.entries)
            if batch.count > found || read.entries.mayHaveMore { pagesWithWork += 1 }
            hasLeftRowsOut = hasLeftRowsOut || read.entries.mayHaveMore
            batch.mayHaveMore = hasLeftRowsOut || read.next != nil
            guard let next = read.next,
                  batch.count < Self.queueLimit,
                  pagesWithWork < Self.queuePages
            else { break }
            cursor = next
        }
        return batch
    }

    /// One page of notices, as the entries a reviewer can act on, and where the
    /// next page starts. ``CommunityReviewBatch/mayHaveMore`` says that some of
    /// this page were left out because nothing could say whether they are
    /// published.
    ///
    /// - Parameter slots: How many entries the queue still has room for, and so
    ///   how many notices this page asks for. One notice makes at most one
    ///   entry, so the page cannot overfill the queue.
    private func queuePage<Database: CommunityDatabase>(
        of query: CKQuery,
        after cursor: Database.Cursor?,
        slots: Int,
        in database: Database
    ) async throws -> (entries: CommunityReviewBatch, next: Database.Cursor?) {
        let notices: [CKRecord]
        let next: Database.Cursor?
        do {
            let (matches, following) = try await Self.page(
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
        var entries = try await hikes
        let sets = try await photographs
        entries.add(sets)
        entries.mayHaveMore = entries.mayHaveMore || sets.mayHaveMore
        return (entries, next)
    }

    /// The record IDs the notices point at through one of their two reference
    /// fields, each once, without the ones no upload could have
    /// (``CommunitySchema/isSubmissionName(_:)``).
    private static func referencedIDs(in notices: [CKRecord], field: String) -> [CKRecord.ID] {
        let ids = notices.compactMap { notice -> CKRecord.ID? in
            guard let id = (notice[field] as? CKRecord.Reference)?.recordID else { return nil }
            guard CommunitySchema.isSubmissionName(id.recordName) else {
                logSkipped(notice)
                return nil
            }
            return id
        }
        return Array(ids.uniqued())
    }

    /// The upload a notice names, or `nil` when it is gone, could not be read or
    /// is another type of record. The notice stays: after a failure that passes,
    /// it is the only pointer to somebody's upload.
    private static func upload(
        namedBy notice: CKRecord,
        of kind: CommunityUploadKind,
        in submissions: [CKRecord.ID: Result<CKRecord, any Error>]
    ) -> CKRecord? {
        guard let reference = notice[kind.noticeField] as? CKRecord.Reference,
              let record = try? submissions[reference.recordID]?.get()
        else { return nil }
        guard record.recordType == kind.submissionType else {
            logSkipped(notice)
            return nil
        }
        return record
    }

    /// No row shows such a notice, so this is all that says it is there.
    private static func logSkipped(_ notice: CKRecord) {
        logger.error(
            "Left a review notice out that names no upload: \(notice.recordID.recordName, privacy: .public)"
        )
    }

    /// The hike half of one look at the queue.
    private func pendingHikes(
        from notices: [CKRecord],
        ids: [CKRecord.ID],
        in database: some CommunityDatabase
    ) async throws -> CommunityReviewBatch {
        guard !ids.isEmpty else { return CommunityReviewBatch() }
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

        let alreadyPublished = try? await published(ids, of: .route, in: database)
        let rows = notices.compactMap { notice in
            Self.pending(from: notice, in: submissions, skipping: alreadyPublished ?? [])
        }
        guard alreadyPublished != nil || rows.isEmpty else { return CommunityReviewBatch(mayHaveMore: true) }
        return CommunityReviewBatch(hikes: rows)
    }

    /// The contribution half of one look at the queue.
    ///
    /// One that is already published must not be offered again. Declining it
    /// would delete the published photographs, and publishing one that an
    /// earlier build published under a random name would put a second copy on
    /// the hike.
    private func pendingPhotos(
        from notices: [CKRecord],
        ids: [CKRecord.ID],
        in database: some CommunityDatabase
    ) async throws -> CommunityReviewBatch {
        guard !ids.isEmpty else { return CommunityReviewBatch() }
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

        let alreadyPublished = try? await published(ids, of: .photos, in: database)
        let rows = notices.compactMap { notice in
            Self.pendingPhotos(from: notice, in: submissions, skipping: alreadyPublished ?? [])
        }
        guard alreadyPublished != nil || rows.isEmpty else { return CommunityReviewBatch(mayHaveMore: true) }
        return CommunityReviewBatch(photographs: rows)
    }

    /// One contributed-photo queue entry, or `nil` for a notice there is
    /// nothing to review behind. One that does not say which hike it is for is
    /// dropped, and a missing credit or place is not.
    private static func pendingPhotos(
        from notice: CKRecord,
        in submissions: [CKRecord.ID: Result<CKRecord, any Error>],
        skipping alreadyPublished: Set<CKRecord.ID>
    ) -> CommunityPendingPhotos? {
        guard let record = upload(namedBy: notice, of: .photos, in: submissions),
              // Longer than any record's name, so a real one is never cut.
              let listingID = BoundedText.bounded(
                  record[CommunitySchema.PhotoSubmission.listing] as? String,
                  to: .keywords
              ),
              // Published already (``pendingPhotos(from:ids:)``).
              !alreadyPublished.contains(record.recordID)
        else { return nil }

        let location = record[CommunitySchema.PhotoSubmission.location] as? CLLocation
        return CommunityPendingPhotos(
            id: notice.recordID.recordName,
            photoSubmissionID: record.recordID.recordName,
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
        guard let record = upload(namedBy: notice, of: .route, in: submissions),
              // Published already, and its notice could not be deleted then
              // (``publish(_:reviewed:)``). Offered again, it could be
              // published again.
              !alreadyPublished.contains(record.recordID)
        else { return nil }

        return CommunityPendingSubmission(
            id: notice.recordID.recordName,
            submissionID: record.recordID.recordName,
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

    /// Which of `submissionIDs` a published record already names, in one query.
    /// Both back-references are QUERYABLE. A submission type never is, which is
    /// why the published one is asked. Read to its last page, because a
    /// submission can have more published records than one.
    ///
    /// Throws when the answer is not whole. The uploads asked about are then left
    /// out of this look, which says so (``CommunityReviewBatch/mayHaveMore``).
    private func published<Database: CommunityDatabase>(
        _ submissionIDs: [CKRecord.ID],
        of kind: CommunityUploadKind,
        in database: Database
    ) async throws -> Set<CKRecord.ID> {
        let references = submissionIDs.map { CKRecord.Reference(recordID: $0, action: .none) }
        let query = CKQuery(
            recordType: kind.publishedType,
            predicate: NSPredicate(format: "%K IN %@", kind.backReference, references)
        )
        do {
            var found: Set<CKRecord.ID> = []
            var cursor: Database.Cursor?
            repeat {
                let (matches, next) = try await Self.page(
                    of: query,
                    after: cursor,
                    resultsLimit: Self.queueLimit,
                    in: database
                )
                for match in matches {
                    guard let reference = try match.1.get()[kind.backReference] as? CKRecord.Reference else { continue }
                    found.insert(reference.recordID)
                }
                cursor = next
            } while cursor != nil
            return found
        } catch {
            Self.logger.error(
                """
                Could not check the review queue against published \(kind.publishedType, privacy: .public) \
                records: \(error.localizedDescription, privacy: .public)
                """
            )
            throw error
        }
    }

    @concurrent
    func publish(_ pending: CommunityPendingSubmission, reviewed route: [RouteCoordinate]) async throws {
        guard let start = route.first, let outline = CommunityRouteOutline.encoded(route) else {
            throw CommunityFailure.nothingToShare
        }
        let record = CKRecord(
            recordType: CommunitySchema.listingType,
            recordID: try Self.publicationID(of: .route, submissionID: pending.submissionID)
        )
        record[CommunitySchema.Listing.submission] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: pending.submissionID),
            // `.none`: deleting a submission must not sweep its listing away,
            // or a takedown would have no order.
            action: .none
        )
        record[CommunitySchema.Listing.title] = pending.title
        record[CommunitySchema.Listing.authorName] = pending.authorName
        record[CommunitySchema.Listing.authorID] = pending.authorID
        record[CommunitySchema.Listing.hikeDate] = pending.hikeDate
        record[CommunitySchema.Listing.distanceMeters] = route.lengthMeters
        record[CommunitySchema.Listing.photoCount] = Int64(pending.photoCount)
        record[CommunitySchema.Listing.location] = CLLocation(
            latitude: start.latitude,
            longitude: start.longitude
        )
        // When the hike became visible, which a search by name sorts by.
        record[CommunitySchema.Listing.publishedAt] = Date()

        let saved: CKRecord
        do {
            saved = try await savePublication(
                record,
                of: .route,
                submissionID: pending.submissionID,
                corrections: [
                    CommunitySchema.Listing.title,
                    CommunitySchema.Listing.photoCount,
                    CommunitySchema.Listing.distanceMeters,
                    CommunitySchema.Listing.location,
                ],
                outline: outline
            )
        } catch {
            throw Self.thrown(from: error, while: "publishing a hike")
        }

        // Read back as the browse path reads it: a listing that cannot be read
        // is published and invisible, and the reviewer should hear so here.
        guard CommunityListing(record: saved) != nil else {
            throw CommunityFailure.unavailable(
                String(localized: "The hike was published but the listing came back unreadable.")
            )
        }

        await clearNotice(pending.id, of: .route)
    }

    /// Deletes a published record and then the submission behind it.
    ///
    /// In that order, because a failure in between has to leave a submission
    /// nobody can find, never a published record that opens on nothing.
    /// Repeatable: a record already gone counts as deleted, so a second try
    /// reaches the submission the first could not delete.
    ///
    /// A hike named as a curated route is refused, because no published one is
    /// (``CommunityListing/init(record:)``). A review notice can be, by whoever
    /// sent it (``CommunityPendingSubmission/prospectiveListing``). So is a name
    /// that is not a published record's. A listing that names something other
    /// than an upload is taken down, and what it names is left alone.
    @concurrent
    func takeDown(
        _ kind: CommunityUploadKind,
        published publishedID: String,
        submissionID: String
    ) async throws -> CommunityTakedownOutcome {
        if kind == .route, CommunityIdentity.isCurated(publishedID) {
            Self.logger.error(
                "Refused to take down \(publishedID, privacy: .public): it is not a published hike."
            )
            throw CommunityFailure.notPermitted
        }
        do {
            let id = CKRecord.ID(recordName: publishedID)
            guard try await isThere(id, as: kind.publishedType) else { throw CommunityFailure.notPermitted }
            _ = try await database.deleteRecord(withID: id)
        } catch let error where Self.isAlreadyGone(error) {
            Self.logger.info(
                """
                Taking a \(kind.publishedType, privacy: .public) down: \
                \(publishedID, privacy: .public) was already unlisted; deleting its submission
                """
            )
        } catch {
            // Nothing has been removed, so the whole takedown failed.
            throw Self.thrown(from: error, while: "taking a \(kind.publishedType) down")
        }
        do {
            let id = CKRecord.ID(recordName: submissionID)
            guard try await isThere(id, as: kind.submissionType) else { return .complete }
            _ = try await database.deleteRecord(withID: id)
        } catch let error where Self.isAlreadyGone(error) {
            Self.logger.info(
                """
                Taking a \(kind.publishedType, privacy: .public) down: submission \
                \(submissionID, privacy: .public) was already deleted
                """
            )
        } catch {
            Self.logger.error(
                """
                Unlisted a \(kind.publishedType, privacy: .public) but could not delete the \
                submission \(submissionID, privacy: .public): \
                \(error.localizedDescription, privacy: .public)
                """
            )
            // Reported rather than thrown, a cancellation included: it is
            // unlisted for everybody, and a throw would say it is not.
            return .unlisted(
                cleanupFailure: Self.failure(from: error, while: "deleting a \(kind.submissionType)")
            )
        }
        return .complete
    }
}
