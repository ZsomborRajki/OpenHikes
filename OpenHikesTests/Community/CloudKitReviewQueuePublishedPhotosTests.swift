//
//  CloudKitReviewQueuePublishedPhotosTests.swift
//  OpenHikesTests
//
//  Contributed photographs whose publication landed and whose queue entry did
//  not go with it. ``CloudKitCommunityTransport/reviewQueue()`` must not offer
//  them again, and `pendingPhotos(from:ids:)` beside it says what that would
//  cost.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

/// The real queue read and the real publication over
/// ``ScriptedCommunityDatabase``, because what is under test is the order of
/// their requests.
@MainActor
@Suite("Review queue: published photographs")
struct CloudKitReviewQueuePublishedPhotosTests {
    /// Publishes the queued set for `photoSubmissionID` with its notice's
    /// delete refused.
    private static func publishLeavingTheNotice(
        _ photoSubmissionID: String,
        in database: ScriptedCommunityDatabase
    ) async throws {
        database.refuseDeletes(
            of: [ReviewQueueFixture.noticeName(for: photoSubmissionID)],
            with: CKError(.networkFailure)
        )
        let queue = try await database.transport.reviewQueue()
        let row = try #require(queue.photographs.first { $0.photoSubmissionID == photoSubmissionID })
        try await database.transport.publishPhotos(ReviewQueueFixture.stamped(row))
    }

    @Test("photographs published while their notice could not be cleared are not offered again")
    func publishedPhotosLeaveTheQueue() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.photos("photos-1"))

        // Not thrown: the publication is reported as the success it was.
        try await Self.publishLeavingTheNotice("photos-1", in: database)

        #expect(database.contains(ReviewQueueFixture.noticeName(for: "photos-1")), "the cleanup was refused")

        for _ in 1...2 {
            let refreshed = try await database.transport.reviewQueue()
            #expect(refreshed.photographs.isEmpty)
        }
        #expect(database.recordNames(of: CommunitySchema.contributionType).count == 1)
        #expect(database.contains("photos-1"), "the published set's photographs are still on their submission")
    }

    @Test("only the published set leaves the queue, and the one beside it stays")
    func unpublishedSetStays() async throws {
        let database = ScriptedCommunityDatabase(
            records: ReviewQueueFixture.photos("photos-1") + ReviewQueueFixture.photos("photos-2")
        )

        try await Self.publishLeavingTheNotice("photos-1", in: database)
        let refreshed = try await database.transport.reviewQueue()

        #expect(refreshed.photographs.map(\.photoSubmissionID) == ["photos-2"])
    }

    @Test("the check asks the published contributions, never a submission type")
    func checkAsksThePublishedType() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.photos("photos-1"))
        try await Self.publishLeavingTheNotice("photos-1", in: database)
        database.forgetRequests()

        _ = try await database.transport.reviewQueue()

        let queried = database.requests.compactMap { request -> String? in
            guard case .query(let recordType, _) = request else { return nil }
            return recordType
        }
        #expect(queried == [CommunitySchema.noticeType, CommunitySchema.contributionType])
    }

    /// The set may be published already, and no screen says so. But a queue
    /// that is not drawn hides everything that waits in it.
    @Test("a check that fails offers the set rather than failing the queue")
    func failedCheckOffersTheSet() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.photos("photos-1"))
        try await Self.publishLeavingTheNotice("photos-1", in: database)
        database.refuseQueries(of: CommunitySchema.contributionType, with: CKError(.networkFailure))

        let refreshed = try await database.transport.reviewQueue()

        #expect(refreshed.photographs.map(\.photoSubmissionID) == ["photos-1"])
    }
}
