//
//  CommunityReviewBatch.swift
//  OpenHikes
//
//  One look at the reviewer's queue: both kinds of thing waiting, from one
//  request.
//
//  **One request**, because the queue is asked for by everybody once a launch,
//  and almost everybody is refused. So ``CommunitySchema/noticeType`` carries
//  both kinds, and a second notice type would double that cost.
//

import Algorithms
import Foundation

/// Everything waiting for a reviewer, in the order the server queued it.
nonisolated struct CommunityReviewBatch: Equatable, Sendable {
    /// Hikes somebody has offered to publish, oldest first.
    var hikes: [CommunityPendingSubmission] = []
    /// Photographs somebody has offered to put on a hike that already exists,
    /// oldest first.
    var photographs: [CommunityPendingPhotos] = []
    /// Whether the look stopped before the end of the queue, at a limit or at a
    /// page that failed, or left out what it could not check. The list says so,
    /// or what it does not show would be taken for none.
    var mayHaveMore = false

    /// Nothing to review. Not the same as not being a reviewer, which only
    /// ``CommunityReviewQueue/isReviewer`` says.
    var isEmpty: Bool { hikes.isEmpty && photographs.isEmpty }

    /// How many things are waiting.
    var count: Int { hikes.count + photographs.count }

    /// Adds what `other` has for submissions that are not here yet: one
    /// can have several notices.
    mutating func add(_ other: Self) {
        hikes = Array((hikes + other.hikes).uniqued(on: \.submissionID))
        photographs = Array((photographs + other.photographs).uniqued(on: \.photoSubmissionID))
    }

    /// What is left without the submissions named, of either kind.
    func excluding(submissions names: Set<String>) -> Self {
        Self(
            hikes: hikes.filter { !names.contains($0.submissionID) },
            photographs: photographs.filter { !names.contains($0.photoSubmissionID) },
            mayHaveMore: mayHaveMore
        )
    }
}
