//
//  ReviewQueueFixture.swift
//  OpenHikesTests
//

import CloudKit
@testable import OpenHikes

/// What an upload or a publication leaves behind, as the transport builds it.
enum ReviewQueueFixture {
    /// A name shaped as every build names an upload, the same one each time
    /// `number` is asked for.
    nonisolated static func uploadName(_ number: Int) -> String {
        "00000000-0000-4000-8000-" + String(format: "%012d", number)
    }

    static func noticeName(for submissionID: String) -> String {
        CommunitySchema.Notice.recordName(forSubmission: submissionID)
    }

    /// A hike submission and the notice queueing it.
    static func hike(_ submissionID: String) -> [CKRecord] {
        let submission = CKRecord(
            recordType: CommunitySchema.submissionType,
            recordID: CKRecord.ID(recordName: submissionID)
        )
        submission[CommunitySchema.Submission.title] = submissionID
        submission[CommunitySchema.Submission.authorName] = "Anna"
        return [submission, notice(for: submissionID, through: CommunitySchema.Notice.submission)]
    }

    /// A photo submission aimed at `listingID`, and the notice queueing it.
    static func photos(_ submissionID: String, onto listingID: String = "listing-1") -> [CKRecord] {
        let submission = CKRecord(
            recordType: CommunitySchema.photoSubmissionType,
            recordID: CKRecord.ID(recordName: submissionID)
        )
        submission[CommunitySchema.PhotoSubmission.listing] = listingID
        submission[CommunitySchema.PhotoSubmission.authorName] = "Aino"
        return [submission, notice(for: submissionID, through: CommunitySchema.Notice.photoSubmission)]
    }

    static func listing(publishing submissionID: String) -> CKRecord {
        let listing = CKRecord(recordType: CommunitySchema.listingType)
        listing[CommunitySchema.Listing.submission] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: submissionID),
            action: .none
        )
        listing[CommunitySchema.Listing.authorID] = "author-\(submissionID)"
        return listing
    }

    static func contribution(publishing photoSubmissionID: String) -> CKRecord {
        let contribution = CKRecord(recordType: CommunitySchema.contributionType)
        contribution[CommunitySchema.Contribution.photoSubmission] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: photoSubmissionID),
            action: .none
        )
        contribution[CommunitySchema.Contribution.authorID] = "author-\(photoSubmissionID)"
        return contribution
    }

    /// `row` as the server hands it over. CloudKit stamps the author on a real
    /// submission and no record made on a device can carry one, and a
    /// publication without one comes back unreadable, by design.
    static func stamped(_ row: CommunityPendingSubmission) -> CommunityPendingSubmission {
        var row = row
        row.authorID = "author-\(row.submissionID)"
        return row
    }

    static func stamped(_ row: CommunityPendingPhotos) -> CommunityPendingPhotos {
        var row = row
        row.authorID = "author-\(row.photoSubmissionID)"
        return row
    }

    /// A notice beside the one an upload is queued under, for any record there
    /// is.
    static func extraNotice(_ number: Int, for name: String, of kind: CommunityUploadKind) -> CKRecord {
        notice(for: name, through: kind.noticeField, named: "extra-\(number)")
    }

    private static func notice(
        for submissionID: String,
        through field: String,
        named name: String? = nil
    ) -> CKRecord {
        let notice = CKRecord(
            recordType: CommunitySchema.noticeType,
            recordID: CKRecord.ID(recordName: name ?? noticeName(for: submissionID))
        )
        notice[field] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: submissionID),
            action: .deleteSelf
        )
        return notice
    }
}
