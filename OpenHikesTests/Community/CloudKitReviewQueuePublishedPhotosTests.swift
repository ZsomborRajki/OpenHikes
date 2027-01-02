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
    private static let first = ReviewQueueFixture.uploadName(1)
    private static let second = ReviewQueueFixture.uploadName(2)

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
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.photos(Self.first))

        // Not thrown: the publication is reported as the success it was.
        try await Self.publishLeavingTheNotice(Self.first, in: database)

        #expect(database.contains(ReviewQueueFixture.noticeName(for: Self.first)), "the cleanup was refused")

        for _ in 1...2 {
            let refreshed = try await database.transport.reviewQueue()
            #expect(refreshed.photographs.isEmpty)
        }
        #expect(database.recordNames(of: CommunitySchema.contributionType).count == 1)
        #expect(database.contains(Self.first), "the published set's photographs are still on their submission")
    }

    @Test("only the published set leaves the queue, and the one beside it stays")
    func unpublishedSetStays() async throws {
        let database = ScriptedCommunityDatabase(
            records: ReviewQueueFixture.photos(Self.first) + ReviewQueueFixture.photos(Self.second)
        )

        try await Self.publishLeavingTheNotice(Self.first, in: database)
        let refreshed = try await database.transport.reviewQueue()

        #expect(refreshed.photographs.map(\.photoSubmissionID) == [Self.second])
    }

    @Test("the check asks the published contributions, never a submission type")
    func checkAsksThePublishedType() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.photos(Self.first))
        try await Self.publishLeavingTheNotice(Self.first, in: database)
        database.forgetRequests()

        _ = try await database.transport.reviewQueue()

        let queried = database.requests.compactMap { request -> String? in
            guard case .query(let recordType, _) = request else { return nil }
            return recordType
        }
        #expect(queried == [CommunitySchema.noticeType, CommunitySchema.contributionType])
    }

    /// The hikes have a check of their own, which answered.
    @Test("a check that fails leaves the sets out, keeps the rest of the queue and says there may be more")
    func failedCheckLeavesTheSetsOut() async throws {
        let hike = ReviewQueueFixture.uploadName(3)
        let database = ScriptedCommunityDatabase(
            records: ReviewQueueFixture.photos(Self.first)
                + ReviewQueueFixture.photos(Self.second)
                + ReviewQueueFixture.hike(hike)
        )
        try await Self.publishLeavingTheNotice(Self.first, in: database)
        database.refuseQueries(of: CommunitySchema.contributionType, with: CKError(.networkFailure))

        let refreshed = try await database.transport.reviewQueue()

        #expect(refreshed.photographs.isEmpty)
        #expect(refreshed.hikes.map(\.submissionID) == [hike])
        #expect(refreshed.mayHaveMore)
    }

    /// An upload can have been published twice, so a page of uploads can have
    /// more published records than one answer holds.
    @Test("a check whose answer takes two pages reads both", arguments: [CommunityUploadKind.route, .photos])
    func aLongCheckIsReadToItsEnd(_ kind: CommunityUploadKind) async throws {
        let names = (1...CloudKitCommunityTransport.queueLimit).map(ReviewQueueFixture.uploadName)
        let uploads = names.flatMap { kind == .route ? ReviewQueueFixture.hike($0) : ReviewQueueFixture.photos($0) }
        let published = ([Self.first] + names).map { name in
            kind == .route
                ? ReviewQueueFixture.listing(publishing: name)
                : ReviewQueueFixture.contribution(publishing: name)
        }
        let database = ScriptedCommunityDatabase(records: uploads + published)

        let queue = try await database.transport.reviewQueue()

        #expect(queue.isEmpty)
        #expect(!queue.mayHaveMore)
    }

    @Test("a failed check of the published hikes leaves the hikes out, and no others")
    func failedCheckLeavesTheHikesOut() async throws {
        let database = ScriptedCommunityDatabase(
            records: ReviewQueueFixture.hike(Self.first) + ReviewQueueFixture.photos(Self.second)
        )
        database.refuseQueries(of: CommunitySchema.listingType, with: CKError(.networkFailure))

        let queue = try await database.transport.reviewQueue()

        #expect(queue.hikes.isEmpty)
        #expect(queue.photographs.map(\.photoSubmissionID) == [Self.second])
        #expect(queue.mayHaveMore)
    }

    /// The pages after it do not take back that something was left out, and a
    /// check that goes on failing does not read the whole queue for nothing.
    @Test("a look whose checks fail says so to its end, and reads no more pages than one that found work")
    func failedChecksAreBounded() async throws {
        let count = (CloudKitCommunityTransport.queuePages + 2) * CloudKitCommunityTransport.queueLimit
        let names = (1...count).map(ReviewQueueFixture.uploadName)
        for read in [names, Array(names.prefix(CloudKitCommunityTransport.queueLimit + 1))] {
            let database = ScriptedCommunityDatabase(records: read.flatMap(ReviewQueueFixture.hike))
            database.refuseQueries(of: CommunitySchema.listingType, with: CKError(.networkFailure))

            let queue = try await database.transport.reviewQueue()

            #expect(queue.isEmpty)
            #expect(queue.mayHaveMore)
            let pages = database.requests.count { request in
                if case .query(CommunitySchema.noticeType, _) = request { true } else { false }
            }
            #expect(pages <= CloudKitCommunityTransport.queuePages)
        }
    }
}
