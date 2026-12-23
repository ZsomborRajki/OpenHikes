//
//  CommunityContributionCheck.swift
//  OpenHikes
//
//  Where a hike's *photographs* are on the way from private to published:
//  ``CommunityPublicationCheck``'s question, asked about the contribution pair
//  of columns and record types. What the app can know is in
//  `CommunityUploadCheck.swift`.
//

import Foundation
import OpenHikesData
import SwiftData

/// How far along a hike's photographs are towards being on somebody else's
/// screen: ``CommunityUploadState`` over ``Hike/communityPhotoSubmissionID``
/// and ``Hike/communityPhotoContributionID``.
///
/// Not ``CommunityPublicationState``, because a hike has both at once and one
/// type would let them be passed the wrong way round.
nonisolated enum CommunityContributionState: CommunityUploadState {
    case awaitingReview
    case notShared
    case published

    /// - Parameters:
    ///   - submissionID: ``Hike/communityPhotoSubmissionID``.
    ///   - contributionID: ``Hike/communityPhotoContributionID``.
    init(submissionID: String?, contributionID: String?) {
        self.init(submissionID: submissionID, resultID: contributionID)
    }
}

/// Asks whether a hiker's contributed photographs have been published, and
/// remembers a yes.
@MainActor
enum CommunityContributionCheck {
    /// Brings `hike`'s ``Hike/communityPhotoContributionID`` up to date, by the
    /// rules of
    /// ``CommunityUploadCheck/refreshUploadResult(of:submission:result:asking:reportingFailureAs:save:)``.
    ///
    /// - Returns: Whether anything was written.
    @discardableResult static func refresh(
        _ hike: Hike,
        transport: any CommunityTransporting,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> Bool {
        await CommunityUploadCheck.refreshUploadResult(
            of: hike,
            submission: \.communityPhotoSubmissionID,
            result: \.communityPhotoContributionID,
            asking: { try await transport.contribution(of: $0) },
            reportingFailureAs: .init(
                couldNotAsk: "Could not check whether contributed photos are published",
                couldNotRecord: "Saw contributed photos go live but could not record it locally"
            ),
            save: save
        )
    }
}
