//
//  CloudKitCommunityTransport+PhotoReview.swift
//  OpenHikes
//
//  The reviewer's half for contributed photographs, and the edit that takes
//  photographs off a submission of either kind. As in
//  `CloudKitCommunityTransport+Reviewing.swift`, the server refuses all of it
//  to everybody outside the `reviewer` role, and nothing here checks for that.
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
    func publishPhotos(_ pending: CommunityPendingPhotos) async throws {
        let record = CKRecord(
            recordType: CommunitySchema.contributionType,
            recordID: CKRecord.ID(
                recordName: CommunitySchema.Contribution.recordName(forSubmission: pending.photoSubmissionID)
            )
        )
        record[CommunitySchema.Contribution.photoSubmission] = CKRecord.Reference(
            // `.none`: deleting a submission must not sweep its published
            // record away, or a takedown would have no order.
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
                of: .photos,
                submissionID: pending.photoSubmissionID,
                corrections: [CommunitySchema.Contribution.photoCount]
            )
        } catch {
            throw Self.thrown(from: error, while: "publishing contributed photos")
        }

        // Read back as the read path reads it: a record that cannot be read is
        // published and invisible, and the reviewer should hear so here.
        guard ContributionRecord(record: saved) != nil else {
            throw CommunityFailure.unavailable(
                String(localized: "The photos were published but the record came back unreadable.")
            )
        }

        await clearNotice(pending.id, of: .photos)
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

    /// The rewritten pins file's name, inside the review screen's own
    /// directory. Not the name ``CloudKitCommunityTransport/stage(_:)`` uploads
    /// under.
    static var reviewedPinsFilename: String { "reviewedPhotoPins.json" }

    /// Rewrites both photo fields together, because they pair by index.
    @concurrent
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        of kind: CommunityUploadKind,
        submissionID: String,
        staging: URL
    ) async throws {
        let id = CKRecord.ID(recordName: submissionID)
        let record: CKRecord
        do {
            // For a current change tag alone, so without the assets: the
            // photographs are on disk already.
            let fetched = try await database.records(for: [id], desiredKeys: [kind.smallField])
            guard let result = fetched[id] else { throw CommunityFailure.noLongerAvailable }
            record = try result.get()
        } catch {
            throw Self.thrown(from: error, while: "reading a submission to edit its photos")
        }

        do {
            if kept.isEmpty {
                // Both fields go, so that an emptied record looks like one that
                // arrived without photographs.
                record[kind.photosField] = nil
                record[kind.photoPinsField] = nil
            } else {
                let pins = try Self.writeJSON(
                    kept.map(\.pin),
                    named: Self.reviewedPinsFilename,
                    in: staging
                )
                record[kind.photosField] = kept.map(\.fileURL).map(CKAsset.init(fileURL:))
                record[kind.photoPinsField] = CKAsset(fileURL: pins)
            }
        } catch {
            throw Self.thrown(from: error, while: "staging a reviewed submission's photos")
        }

        do {
            // `.changedKeys`, so that the small field is not written back over
            // what somebody has made of it since the fetch.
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
