//
//  CommunityUploadKind.swift
//  OpenHikes
//
//  The two things a hiker can send to the public database, and the records each
//  is made of there. The columns a hike has for each are in
//  `CommunityUploadQueueing.swift`.
//

import Foundation

/// Which of a hike's two uploads is being talked about.
nonisolated enum CommunityUploadKind {
    /// Photographs contributed to a trail that was already in the list.
    case photos
    /// The hike itself, with its details and pictures.
    case route
}

/// The record types and fields of each kind. Why there are two of everything is
/// in ``CommunitySchema``.
nonisolated extension CommunityUploadKind {
    /// What the hiker uploads.
    var submissionType: String {
        switch self {
        case .route: CommunitySchema.submissionType
        case .photos: CommunitySchema.photoSubmissionType
        }
    }

    /// What a reviewer publishes from it.
    var publishedType: String {
        switch self {
        case .route: CommunitySchema.listingType
        case .photos: CommunitySchema.contributionType
        }
    }

    /// The field of ``publishedType`` that names the submission. QUERYABLE on
    /// both types.
    var backReference: String {
        switch self {
        case .route: CommunitySchema.Listing.submission
        case .photos: CommunitySchema.Contribution.photoSubmission
        }
    }

    /// The field of a queue notice that names the submission.
    var noticeField: String {
        switch self {
        case .route: CommunitySchema.Notice.submission
        case .photos: CommunitySchema.Notice.photoSubmission
        }
    }

    /// The field of ``submissionType`` with the photographs.
    var photosField: String {
        switch self {
        case .route: CommunitySchema.Submission.photos
        case .photos: CommunitySchema.PhotoSubmission.photos
        }
    }

    /// The field of ``submissionType`` with their pins.
    var photoPinsField: String {
        switch self {
        case .route: CommunitySchema.Submission.photoPins
        case .photos: CommunitySchema.PhotoSubmission.photoPins
        }
    }

    /// A small text field of ``submissionType``, for a fetch that wants the
    /// record and none of its files.
    var smallField: String {
        switch self {
        case .route: CommunitySchema.Submission.title
        case .photos: CommunitySchema.PhotoSubmission.authorName
        }
    }

    /// The record name `submissionID` is published under. Publications of
    /// earlier builds have other names
    /// (``CommunitySchema/Listing/recordName(forSubmission:)``).
    func publishedName(forSubmission submissionID: String) -> String {
        switch self {
        case .route: CommunitySchema.Listing.recordName(forSubmission: submissionID)
        case .photos: CommunitySchema.Contribution.recordName(forSubmission: submissionID)
        }
    }
}
