//
//  CommunityTakedownOutcome.swift
//  OpenHikes
//
//  What a reviewer's takedown did, of a published hike or of a set of
//  contributed photographs.
//
//  A takedown is two deletes, and the first is what hikers see: once the
//  published record is gone, so is the hike, for everybody. So a failure of the
//  second is a result and not a throw, which would read as *nothing was
//  removed*. ``CommunityReviewQueue/outcomes`` keeps it, because nothing else
//  leads back to the submission, which anybody who holds its record name can
//  still read. A failure *before* the first delete is a throw: nothing has
//  changed.
//
//  The order is
//  ``CloudKitCommunityTransport/takeDown(_:published:submissionID:)``'s.
//

import Foundation

/// How far a takedown got when it did not throw.
nonisolated enum CommunityTakedownOutcome: Equatable, Sendable {
    /// Both records are gone.
    case complete
    /// Unlisted, and so gone for everybody, but the submission behind it could
    /// not be deleted. It is in no list, and only somebody who already holds
    /// its record name can read it. Taking the same thing down again finishes
    /// the job.
    case unlisted(cleanupFailure: CommunityFailure)
}
