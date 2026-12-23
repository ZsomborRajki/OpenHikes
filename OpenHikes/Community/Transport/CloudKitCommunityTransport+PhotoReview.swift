//
//  CloudKitCommunityTransport+PhotoReview.swift
//  OpenHikes
//
//  The reviewer's half for contributed photographs. As in
//  `CloudKitCommunityTransport+Reviewing.swift`, the server refuses all of it
//  to everybody outside the `reviewer` role, and nothing here checks for that.
//
//  ``rewritePhotos(of:keeping:cheapKey:photosField:pinsField:staging:)`` is the
//  one edit of a submission, for a hike's too, and it runs before any published
//  record names it.
//

import CloudKit
import CoreLocation
import Foundation
import os

nonisolated extension CloudKitCommunityTransport {

    @concurrent
    func photos(
        ofPending pending: CommunityPendingPhotos,
        downloadingInto directory: URL
    ) async throws -> CommunityPhotoContribution {
        let record: CKRecord
        do {
            // By record name and never by a query: the type has no index, so
            // that pending uploads cannot be listed.
            record = try await database.record(
                for: CKRecord.ID(recordName: pending.photoSubmissionID)
            )
        } catch {
            throw Self.thrown(from: error, while: "opening contributed photos")
        }

        try Task.checkCancellation()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        let assets = record[CommunitySchema.PhotoSubmission.photos] as? [CKAsset] ?? []
        let decoded = Self.decodePins(
            in: record,
            field: CommunitySchema.PhotoSubmission.photoPins
        )
        try Task.checkCancellation()
        let downloaded = Self.copyPhotos(assets, into: directory)
        if downloaded.count != assets.count {
            Self.logger.error(
                """
                Contributed photos \(pending.id, privacy: .public) kept \
                \(downloaded.count) of \(assets.count).
                """
            )
        }

        return CommunityPhotoContribution(
            // The *notice*'s name while this is still pending
            // (``CommunityPendingPhotos/prospectiveListing``).
            id: pending.id,
            photoSubmissionID: pending.photoSubmissionID,
            authorName: pending.authorName,
            authorID: pending.authorID,
            publishedAt: pending.noticedAt,
            photoPins: Self.pins(
                decoded,
                for: downloaded,
                of: assets.count,
                takenOn: pending.takenOn
            ),
            photoFileURLs: downloaded.map(\.url),
            // What the rewrite is judged against
            // (``CommunityReviewSubject/hasEveryPhoto``).
            photosOnRecord: assets.count
        )
    }

    @concurrent
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        ofPending pending: CommunityPendingPhotos,
        staging: URL
    ) async throws {
        try await rewritePhotos(
            of: CKRecord.ID(recordName: pending.photoSubmissionID),
            keeping: kept,
            cheapKey: CommunitySchema.PhotoSubmission.authorName,
            photosField: CommunitySchema.PhotoSubmission.photos,
            pinsField: CommunitySchema.PhotoSubmission.photoPins,
            staging: staging
        )
    }

    @concurrent
    func publishPhotos(
        _ pending: CommunityPendingPhotos
    ) async throws -> CommunityPhotoContribution {
        try await Self.publishPhotos(pending, in: CloudKitReviewDatabase(containerIdentifier: containerIdentifier))
    }

    /// ``publishPhotos(_:)`` against `database`: the public one in the app, a
    /// script in a suite.
    @concurrent
    static func publishPhotos(
        _ pending: CommunityPendingPhotos,
        in database: some CommunityReviewDatabase
    ) async throws -> CommunityPhotoContribution {
        let record = CKRecord(
            recordType: CommunitySchema.contributionType,
            recordID: CKRecord.ID(
                recordName: CommunitySchema.Contribution.recordName(forSubmission: pending.photoSubmissionID)
            )
        )
        record[CommunitySchema.Contribution.photoSubmission] = CKRecord.Reference(
            // `.none`: deleting a submission must not sweep its published
            // record away, or ``takeDownPhotos(_:)`` would have no order.
            recordID: CKRecord.ID(recordName: pending.photoSubmissionID),
            action: .none
        )
        record[CommunitySchema.Contribution.listing] = pending.listingID
        record[CommunitySchema.Contribution.authorName] = pending.authorName
        record[CommunitySchema.Contribution.authorID] = pending.authorID
        record[CommunitySchema.Contribution.photoCount] = Int64(pending.photoCount)
        // When they became visible, which is what orders a hike's contributed
        // sets.
        record[CommunitySchema.Contribution.publishedAt] = Date()

        let saved: CKRecord
        do {
            saved = try await savePublication(
                record,
                of: pending.photoSubmissionID,
                through: CommunitySchema.Contribution.photoSubmission,
                corrections: [CommunitySchema.Contribution.photoCount],
                in: database
            )
        } catch {
            throw Self.thrown(from: error, while: "publishing contributed photos")
        }

        // Read back as the read path reads it: a record that cannot be read is
        // published and invisible, and the reviewer should hear so here.
        guard let entry = ContributionRecord(record: saved) else {
            throw CommunityFailure.unavailable(
                String(localized: "The photos were published but the record came back unreadable.")
            )
        }

        // The photographs are live, so a failure from here on is not a failed
        // publication. It leaves a notice that the next look at the queue
        // filters out.
        do {
            _ = try await database.deleteRecord(withID: CKRecord.ID(recordName: pending.id))
        } catch {
            Self.logger.error(
                """
                Published contributed photos but could not clear the queue entry \
                \(pending.id, privacy: .public): \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }

        return CommunityPhotoContribution(
            id: entry.id,
            photoSubmissionID: entry.photoSubmissionID,
            authorName: entry.authorName,
            authorID: entry.authorID,
            publishedAt: entry.publishedAt,
            // What comes back is the decision, and not a second download.
            photoPins: [],
            photoFileURLs: [],
            photosOnRecord: pending.photoCount
        )
    }

    @concurrent
    func declinePhotos(_ pending: CommunityPendingPhotos) async throws {
        try await Self.declinePhotos(pending, in: CloudKitReviewDatabase(containerIdentifier: containerIdentifier))
    }

    /// ``declinePhotos(_:)`` against `database`: the public one in the app, a
    /// script in a suite.
    @concurrent
    static func declinePhotos(
        _ pending: CommunityPendingPhotos,
        in database: some CommunityReviewDatabase
    ) async throws {
        do {
            try await deleteDeclined(
                pending.photoSubmissionID,
                publishedAs: CommunitySchema.Contribution.recordName(forSubmission: pending.photoSubmissionID),
                ofType: CommunitySchema.contributionType,
                through: CommunitySchema.Contribution.photoSubmission,
                in: database
            )
        } catch {
            throw Self.thrown(from: error, while: "declining contributed photos")
        }
    }

    @concurrent
    func takeDownPhotos(_ contribution: CommunityPhotoAttribution) async throws -> CommunityTakedownOutcome {
        // Taken here, so that the closure does not capture this struct.
        let publicDatabase = database
        return try await Self.takeDownPhotos(contribution, deleting: { id in
            _ = try await publicDatabase.deleteRecord(withID: id)
        })
    }

    /// ``takeDownPhotos(_:)`` with the delete passed in, which is what a suite
    /// calls.
    static func takeDownPhotos(
        _ contribution: CommunityPhotoAttribution,
        deleting delete: (CKRecord.ID) async throws -> Void
    ) async throws -> CommunityTakedownOutcome {
        try await takeDown(
            published: contribution.contributionID,
            submission: contribution.photoSubmissionID,
            describing: "contributed photos",
            deleting: delete
        )
    }

    /// Whether `error` says the record it was deleting was not there.
    ///
    /// Which of two spellings a delete of one missing record raises has not
    /// been observed, so both are read: a direct `unknownItem`, and a
    /// `partialFailure` in which every item is one. With any other reason in
    /// it, it is a real failure.
    static func isAlreadyGone(_ error: any Error) -> Bool {
        guard let cloudKitError = error as? CKError else { return false }
        if cloudKitError.code == .unknownItem { return true }
        guard cloudKitError.code == .partialFailure,
              let items = cloudKitError.partialErrorsByItemID,
              !items.isEmpty
        else { return false }
        return items.values.allSatisfy { ($0 as? CKError)?.code == .unknownItem }
    }

    /// Rewrites a submission's two photo fields so that they carry only `kept`.
    /// Both together, because they pair by index.
    ///
    /// - Parameter cheapKey: One small text field, never the assets: the fetch
    ///   is only for a current change tag, and the photographs are on disk
    ///   already.
    func rewritePhotos(
        of id: CKRecord.ID,
        keeping kept: [CommunityKeptPhoto],
        cheapKey: String,
        photosField: String,
        pinsField: String,
        staging: URL
    ) async throws {
        let record: CKRecord
        do {
            let fetched = try await database.records(for: [id], desiredKeys: [cheapKey])
            guard let result = fetched[id] else { throw CommunityFailure.noLongerAvailable }
            record = try result.get()
        } catch {
            throw Self.thrown(from: error, while: "reading a submission to edit its photos")
        }

        do {
            if kept.isEmpty {
                // Both fields go, so that an emptied record looks like one that
                // arrived without photographs.
                record[photosField] = nil
                record[pinsField] = nil
            } else {
                let pins = try Self.writeJSON(
                    kept.map(\.pin),
                    named: Self.reviewedPinsFilename,
                    in: staging
                )
                record[photosField] = kept.map(\.fileURL).map(CKAsset.init(fileURL:))
                record[pinsField] = CKAsset(fileURL: pins)
            }
        } catch {
            throw Self.thrown(from: error, while: "staging a reviewed submission's photos")
        }

        do {
            // `.changedKeys`, because this copy has one field: any policy that
            // sent the whole record would erase the rest.
            let (saved, _) = try await database.modifyRecords(
                saving: [record],
                deleting: [],
                savePolicy: .changedKeys,
                atomically: true
            )
            if let result = saved[id] { _ = try result.get() }
        } catch {
            throw Self.thrown(from: error, while: "removing photos from a submission")
        }
    }
}
