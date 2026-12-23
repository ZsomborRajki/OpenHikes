//
//  CloudKitCommunityTransport+Photos.swift
//  OpenHikes
//
//  The conversation with the public database about photographs offered to a
//  trail that is already in the list. It follows the hike's half in shape and
//  order.
//
//  The target is a string, a ``CommunityIdentity``, and not a reference,
//  because an OpenStreetMap route has no record. So nothing cascades: taking a
//  hike down leaves its contributions where nobody can reach them.
//
//  ``contribution(of:)`` leans on
//  ``CommunitySchema/Contribution/photoSubmission`` being QUERYABLE and
//  ``contributedPhotos(for:excluding:downloadingInto:)`` on
//  ``CommunitySchema/Contribution/listing``. Without the first, a contributor's
//  own screen says *waiting for review* for good.
//

import CloudKit
import CoreLocation
import Foundation
import OpenHikesData
import os

nonisolated extension CloudKitCommunityTransport {

    // MARK: - Contributing

    /// Uploads a set of contributed photographs and queues it for review, in
    /// that order, as two saves (see `CommunityQueueing.swift`).
    @concurrent
    func submitPhotos(_ draft: CommunityPhotoDraft) async throws -> String {
        guard !draft.photoFileURLs.isEmpty else { throw CommunityFailure.noPhotosToShare }
        // Asked before anything is uploaded, because a write needs an account.
        guard try await writer.accountStatus() == .available else {
            throw CommunityFailure.notSignedIn
        }

        let record = CKRecord(recordType: CommunitySchema.photoSubmissionType)
        record[CommunitySchema.PhotoSubmission.listing] = draft.target.listingID
        record[CommunitySchema.PhotoSubmission.authorName] = draft.authorName
        record[CommunitySchema.PhotoSubmission.takenOn] = draft.takenOn
        if let start = draft.startCoordinate {
            record[CommunitySchema.PhotoSubmission.location] = CLLocation(
                latitude: start.latitude,
                longitude: start.longitude
            )
        }

        do {
            // A `CKAsset` is a file, so the pins go into the directory the
            // caller deletes however the attempt ends.
            let pins = try Self.writeJSON(
                draft.photoPins,
                named: "photoPins.json",
                in: draft.stagingDirectory
            )
            record[CommunitySchema.PhotoSubmission.photoPins] = CKAsset(fileURL: pins)
            record[CommunitySchema.PhotoSubmission.photos] = draft.photoFileURLs
                .map(CKAsset.init(fileURL:))
        } catch {
            throw Self.thrown(from: error, while: "staging contributed photos")
        }

        let submissionID: String
        do {
            submissionID = try await writer.save(record).recordID.recordName
        } catch {
            if RequestCancellation.covers(error) { throw CancellationError() }
            throw Self.hikerWriteFailure(from: error, while: "contributing photos")
        }

        // Thrown with the submission's name, or a retry uploads everything
        // again.
        try await queueUploaded(submissionID, through: queuePhotosForReview)
        return submissionID
    }

    @concurrent
    func contribution(of photoSubmissionID: String) async throws -> String? {
        let reference = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: photoSubmissionID),
            action: .none
        )
        let query = CKQuery(
            recordType: CommunitySchema.contributionType,
            predicate: NSPredicate(
                format: "%K == %@",
                CommunitySchema.Contribution.photoSubmission,
                reference
            )
        )
        do {
            let (matches, _) = try await database.records(matching: query, resultsLimit: 1)
            return try matches.first?.1.get().recordID.recordName
        } catch {
            throw Self.thrown(from: error, while: "checking whether photos are published")
        }
    }

    // MARK: - Reading a hike's contributions

    /// How many published sets one hike's query may return. The oldest are
    /// kept, so that a gallery does not reshuffle.
    static var maximumContributions: Int { 20 }

    /// How many contributed photographs one hike may download. Twenty sets of
    /// ``CommunityPublisher/maximumPhotos`` would be hundreds of megabytes for
    /// one tap on a row.
    ///
    /// It is checked before the fetch, against
    /// ``CommunitySchema/Contribution/photoCount``. A set that would overflow
    /// stops the list and is not skipped, or a hike's gallery would depend on
    /// what happened to fit.
    static var maximumContributedPhotos: Int { 60 }

    @concurrent
    func contributedPhotos(
        for listingID: String,
        excluding: Set<String>,
        downloadingInto directory: URL
    ) async throws -> [CommunityPhotoContribution] {
        let query = CKQuery(
            recordType: CommunitySchema.contributionType,
            predicate: NSPredicate(
                format: "%K == %@",
                CommunitySchema.Contribution.listing,
                listingID
            )
        )
        // Oldest first, so that a set published today lands at the end of the
        // gallery.
        query.sortDescriptors = [
            NSSortDescriptor(key: CommunitySchema.Contribution.publishedAt, ascending: true)
        ]

        let published: [ContributionRecord]
        do {
            // Blocked contributors are excluded before the fetch, because the
            // download is the cost.
            published = Self.withinBudget(try await sets(matching: query, excluding: excluding))
        } catch {
            throw Self.thrown(from: error, while: "reading a hike's contributed photos")
        }
        guard !published.isEmpty else { return [] }

        try Task.checkCancellation()
        let submissionIDs = published.map { CKRecord.ID(recordName: $0.photoSubmissionID) }
        let submissions: [CKRecord.ID: Result<CKRecord, any Error>]
        do {
            // The assets come with it: this is the download.
            submissions = try await database.records(for: submissionIDs)
        } catch {
            throw Self.thrown(from: error, while: "downloading a hike's contributed photos")
        }

        // As in ``contents(of:downloadingInto:)``: a screen that has gone has
        // deleted the directory.
        try Task.checkCancellation()
        return published.compactMap { entry in
            guard let record = try? submissions[CKRecord.ID(recordName: entry.photoSubmissionID)]?
                .get()
            else { return nil }
            return Self.contribution(entry, from: record, downloadingInto: directory)
        }
    }

    /// The published sets on this hike that the hiker is allowed to see, in the
    /// order the server returned them.
    ///
    /// ``CommunitySchema/Contribution/authorID`` has no index, so blocked sets
    /// are removed after the server has counted them. It pages, or one blocked
    /// contributor with twenty sets would hide everybody else's
    /// (``CommunityPageBudget``).
    private func sets(
        matching query: CKQuery,
        excluding: Set<String>
    ) async throws -> [ContributionRecord] {
        try await Self.collect(
            query,
            limit: Self.maximumContributions,
            excluding: excluding,
            in: CloudKitReviewDatabase(containerIdentifier: containerIdentifier),
            reason: "reading a hike's contributed photos",
            decoding: ContributionRecord.init(record:)
        )
    }

    /// One published set, with its photographs copied into a directory of its
    /// own: the files are named by their index, and two sets would write over
    /// each other.
    private static func contribution(
        _ entry: ContributionRecord,
        from record: CKRecord,
        downloadingInto parent: URL
    ) -> CommunityPhotoContribution? {
        let directory = parent.appending(
            path: "contributed-\(entry.id)",
            directoryHint: .isDirectory
        )
        guard (try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )) != nil else { return nil }

        let assets = record[CommunitySchema.PhotoSubmission.photos] as? [CKAsset] ?? []
        // Not named `pins`, which would shadow the function below.
        let decoded = decodePins(in: record, field: CommunitySchema.PhotoSubmission.photoPins)
        let downloaded = copyPhotos(assets, into: directory)
        guard !downloaded.isEmpty else { return nil }
        if downloaded.count != assets.count {
            logger.error(
                """
                Contributed photos \(entry.id, privacy: .public) kept \
                \(downloaded.count) of \(assets.count).
                """
            )
        }
        return CommunityPhotoContribution(
            id: entry.id,
            photoSubmissionID: entry.photoSubmissionID,
            authorName: entry.authorName,
            authorID: entry.authorID,
            publishedAt: entry.publishedAt,
            // Paired by index, on the terms of ``pins(_:for:of:takenOn:)``.
            photoPins: pins(
                decoded,
                for: downloaded,
                of: assets.count,
                takenOn: entry.publishedAt
            ),
            photoFileURLs: downloaded.map(\.url),
            // The record's count and not the survivors'
            // (``CommunityReviewSubject/hasEveryPhoto``).
            photosOnRecord: assets.count
        )
    }

    /// The sets that fit inside ``maximumContributedPhotos``, oldest first. The
    /// first is taken however large it is, or a hike whose only set is over the
    /// budget would show nothing.
    static func withinBudget(_ published: [ContributionRecord]) -> [ContributionRecord] {
        var total = 0
        var kept: [ContributionRecord] = []
        for entry in published {
            guard kept.isEmpty || total + entry.photoCount <= maximumContributedPhotos else {
                logger.debug(
                    """
                    Stopped at \(kept.count) contributed sets for this hike: \
                    the next would take it past \(maximumContributedPhotos) photos.
                    """
                )
                break
            }
            total += entry.photoCount
            kept.append(entry)
        }
        return kept
    }

    /// What a published contribution record says, before its photographs have
    /// been fetched.
    struct ContributionRecord: CommunityBlockableRow, Sendable {
        var id: String
        var photoSubmissionID: String
        var authorName: String
        var authorID: String
        var publishedAt: Date
        /// How many photographs the reviewer published, read before the assets,
        /// so that ``maximumContributedPhotos`` can bound the download. Nothing
        /// draws it.
        var photoCount: Int

        /// Never `nil`: a set always came from somebody.
        var blockableAuthorID: String? { authorID }

        /// Spelled out because the failable initializer suppresses the
        /// memberwise one, which `CommunityContributionBudgetTests` needs.
        init(
            id: String,
            photoSubmissionID: String,
            authorName: String,
            authorID: String,
            publishedAt: Date,
            photoCount: Int
        ) {
            self.id = id
            self.photoSubmissionID = photoSubmissionID
            self.authorName = authorName
            self.authorID = authorID
            self.publishedAt = publishedAt
            self.photoCount = photoCount
        }

        /// `nil` without an ``CommunitySchema/Contribution/authorID``, because
        /// nobody could block that contributor
        /// (``CommunityListing/init(record:)``).
        init?(record: CKRecord) {
            guard let reference = record[CommunitySchema.Contribution.photoSubmission]
                as? CKRecord.Reference,
                let creator = (record[CommunitySchema.Contribution.authorID] as? String)
                .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }),
                !creator.isEmpty
            else { return nil }
            id = record.recordID.recordName
            photoSubmissionID = reference.recordID.recordName
            authorID = creator
            // Bounded because a stranger wrote it.
            authorName = BoundedText.boundedOrEmpty(
                record[CommunitySchema.Contribution.authorName] as? String,
                to: .credit
            )
            publishedAt = record[CommunitySchema.Contribution.publishedAt] as? Date
                ?? record.creationDate
                ?? .distantPast
            // A missing count is zero, which shows the set and costs it nothing
            // of the budget.
            photoCount = Int(record[CommunitySchema.Contribution.photoCount] as? Int64 ?? 0)
        }
    }
}
