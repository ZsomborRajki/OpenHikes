//
//  SeededCommunityTransport+Queueing.swift
//  OpenHikes
//
//  The queueing half of an upload, and whether it is still there, for the
//  stand-in database.
//

#if DEBUG

import Foundation

nonisolated extension SeededCommunityTransport {

    // A submission this stand-in makes is in the queue at once, so there is
    // nothing to repair, and it succeeds as the real one does for a submission
    // already queued. The failure between the two saves is scripted through
    // ``CommunityRecordWriting``.

    @concurrent
    func queueForReview(submissionID: String) async throws {
        guard scenario != .failing else { throw CommunityFailure.notSignedIn }
    }

    @concurrent
    func holdsSubmission(_ submissionID: String) async throws -> Bool {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        return scenario != .declined
    }

    @concurrent
    func queuePhotosForReview(submissionID: String) async throws {
        guard scenario != .failing else { throw CommunityFailure.notSignedIn }
    }
}

#endif
