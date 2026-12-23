//
//  Hike+CommunityQueueing.swift
//  OpenHikesData
//

import Foundation

/// Apart from the columns it reads, so that a suite can ask it without a store.
nonisolated enum CommunityQueueingMarker {
    /// The submission still owed a review-queue entry, or `nil`.
    ///
    /// The marker is ignored once a result has been seen, because a reviewer
    /// had it then, and once a different submission has replaced it, or
    /// finishing it would put an abandoned upload in front of a reviewer. An
    /// empty submission column does not count against it: the two are in two
    /// stores, and a commit across both is not atomic.
    static func pendingID(
        marker: String?,
        submissionID: String?,
        resultID: String?
    ) -> String? {
        guard let marker, resultID == nil else { return nil }
        guard submissionID == nil || submissionID == marker else { return nil }
        return marker
    }
}

public extension Hike {
    /// ``HikeLocalState/unqueuedSubmissionID``, while it still counts.
    var pendingCommunityQueueing: String? {
        CommunityQueueingMarker.pendingID(
            marker: unqueuedSubmissionID,
            submissionID: communitySubmissionID,
            resultID: communityListingID
        )
    }

    /// ``HikeLocalState/unqueuedPhotoSubmissionID``, while it still counts.
    var pendingCommunityPhotoQueueing: String? {
        CommunityQueueingMarker.pendingID(
            marker: unqueuedPhotoSubmissionID,
            submissionID: communityPhotoSubmissionID,
            resultID: communityPhotoContributionID
        )
    }
}
