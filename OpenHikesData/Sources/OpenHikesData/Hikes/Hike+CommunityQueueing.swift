//
//  Hike+CommunityQueueing.swift
//  OpenHikesData
//

import Foundation

/// An upload to the community that this device began and has no answer to: one
/// on its way, one whose answer was lost, or one the app was closed over.
nonisolated public struct UnansweredCommunityUpload: Codable, Equatable, Sendable {
    public let submissionID: String
    /// The photographs that went with it, to be marked sent once it is known to
    /// have arrived.
    public let photoIDs: [UUID]
    /// The submission the hike named as this one began, which this one takes the
    /// place of. Any other name there since is another device's upload.
    public let replacedSubmissionID: String?
    /// When it was last known to be on its way: as it began, and again as its
    /// answer was lost.
    public var lastSentAt: Date

    public init(submissionID: String, photoIDs: [UUID], lastSentAt: Date, replacedSubmissionID: String? = nil) {
        self.submissionID = submissionID
        self.photoIDs = photoIDs
        self.lastSentAt = lastSentAt
        self.replacedSubmissionID = replacedSubmissionID
    }
}

/// The photographs of one upload that arrived, a hike's or a contributed set.
nonisolated public struct SentCommunityPhotos: Codable, Equatable, Sendable {
    public let submissionID: String
    public let photoIDs: [UUID]
    /// The ``HikePhoto/sentToCommunityAt`` this upload gave those of them that
    /// had none. A photograph with another date was up there before it.
    public let sentAt: Date

    public init(submissionID: String, photoIDs: [UUID], sentAt: Date) {
        self.submissionID = submissionID
        self.photoIDs = photoIDs
        self.sentAt = sentAt
    }
}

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
    /// The submission this device still has to finish sending:
    /// ``HikeLocalState/unansweredUpload``, whatever the columns say, because it
    /// is the only name that copy has, or else
    /// ``HikeLocalState/unqueuedSubmissionID``, while it still counts.
    var pendingCommunityQueueing: String? {
        unansweredUpload?.submissionID ?? CommunityQueueingMarker.pendingID(
            marker: unqueuedSubmissionID,
            submissionID: communitySubmissionID,
            resultID: communityListingID
        )
    }

    /// The submission a removal request about this hike names, or `nil` for a
    /// hike that was never sent. An unfinished upload comes first: for one the
    /// app was closed over, no column names it.
    var communitySubmissionToWithdraw: String? { pendingCommunityQueueing ?? communitySubmissionID }

    /// ``pendingCommunityQueueing`` for contributed photographs.
    var pendingCommunityPhotoQueueing: String? {
        unansweredPhotoUpload?.submissionID ?? CommunityQueueingMarker.pendingID(
            marker: unqueuedPhotoSubmissionID,
            submissionID: communityPhotoSubmissionID,
            resultID: communityPhotoContributionID
        )
    }
}
