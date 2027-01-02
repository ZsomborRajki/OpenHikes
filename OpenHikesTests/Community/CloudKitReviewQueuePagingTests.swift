//
//  CloudKitReviewQueuePagingTests.swift
//  OpenHikesTests
//
//  How much of the queue one look reads, once notices that are not work are
//  taken out of it.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

/// The queue shows at most fifty entries, oldest first. Notices are filtered
/// after the server has counted them — one whose submission is already
/// published, because the delete after a publication failed, is left out — so
/// a ceiling on *notices* let fifty leftovers fill the front of the queue and
/// hide the work behind them on every look, with no cursor kept to reach it.
/// The ceiling is on entries a reviewer can act on, and a page spent on
/// leftovers buys another, within a budget.
///
/// These run the real queue read, and the real publication where one is part
/// of the story, over ``ScriptedCommunityDatabase``. No suite may reach the
/// public database.
@MainActor
@Suite("Review queue: paging past leftovers")
struct CloudKitReviewQueuePagingTests {
    private static func hikeIDs(_ range: ClosedRange<Int>) -> [String] {
        range.map(ReviewQueueFixture.uploadName)
    }

    private static func photoIDs(_ range: ClosedRange<Int>) -> [String] {
        range.map { ReviewQueueFixture.uploadName(1_000_000 + $0) }
    }

    /// Queued hikes, oldest first.
    private static func queued(_ ids: [String]) -> [CKRecord] {
        ids.flatMap(ReviewQueueFixture.hike)
    }

    /// Queued hikes that are already published, their notices left behind.
    private static func leftovers(_ ids: [String]) -> [CKRecord] {
        queued(ids) + ids.map(ReviewQueueFixture.listing(publishing:))
    }

    /// The pages of the notice query one look asked for, by how many rows each
    /// asked for.
    private static func noticePages(in database: ScriptedCommunityDatabase) -> [Int] {
        database.requests.compactMap { request in
            guard case .query(CommunitySchema.noticeType, let resultsLimit) = request else { return nil }
            return resultsLimit
        }
    }

    /// The scene the issue describes, built through the real publication:
    /// fifty hikes published while every cleanup after them was refused, then
    /// one more submission.
    @Test("a first page of published hikes does not hide the submission behind it")
    func publishedPageDoesNotHideWork() async throws {
        let published = Self.hikeIDs(1...50)
        let database = ScriptedCommunityDatabase(records: Self.queued(published))
        database.refuseDeletes(of: published.map(ReviewQueueFixture.noticeName), with: CKError(.networkFailure))
        for row in try await database.transport.reviewQueue().hikes {
            try await database.transport.publish(ReviewQueueFixture.stamped(row), reviewed: Fixture.ridgeRoute)
        }
        #expect(database.recordNames(of: CommunitySchema.noticeType).count == 50, "every cleanup was refused")

        database.insert(Self.queued(Self.hikeIDs(51...51)))
        let queue = try await database.transport.reviewQueue()

        #expect(queue.hikes.map(\.submissionID) == Self.hikeIDs(51...51))
    }

    @Test("a first page of published photographs does not hide the hike behind it")
    func publishedPhotosDoNotHideWork() async throws {
        let published = Self.photoIDs(1...50)
        let database = ScriptedCommunityDatabase(
            records: published.flatMap { ReviewQueueFixture.photos($0) }
                + published.map(ReviewQueueFixture.contribution(publishing:))
                + Self.queued(Self.hikeIDs(1...1))
        )

        let queue = try await database.transport.reviewQueue()

        #expect(queue.photographs.isEmpty)
        #expect(queue.hikes.map(\.submissionID) == Self.hikeIDs(1...1))
    }

    /// Each later page asks only for the slots still empty, so the ceiling
    /// holds and nothing newer can take an older entry's place.
    @Test("the ceiling is fifty entries to act on, the oldest fifty")
    func ceilingCountsWorkOldestFirst() async throws {
        let database = ScriptedCommunityDatabase(
            records: Self.leftovers(Self.hikeIDs(1...10)) + Self.queued(Self.hikeIDs(11...70))
        )

        let queue = try await database.transport.reviewQueue()

        #expect(queue.hikes.map(\.submissionID) == Self.hikeIDs(11...60))
        #expect(Self.noticePages(in: database) == [50, 10])
    }

    /// The ordinary queue: nothing filtered out, so the first page is the
    /// answer however much is behind it, and nothing asks for a second.
    @Test("a queue with nothing to skip costs one page", arguments: [30, 50, 60])
    func nothingToSkipCostsOnePage(queued count: Int) async throws {
        let database = ScriptedCommunityDatabase(records: Self.queued(Self.hikeIDs(1...count)))

        let queue = try await database.transport.reviewQueue()

        #expect(queue.hikes.map(\.submissionID) == Self.hikeIDs(1...min(count, 50)))
        #expect(queue.mayHaveMore == (count > 50))
        #expect(Self.noticePages(in: database) == [50])
    }

    /// However many leftovers there are, a page of nothing else is not what the
    /// look stops on.
    @Test("pages of nothing but leftovers do not use up the look")
    func leftoverPagesAreReadPast() async throws {
        let leftovers = (CloudKitCommunityTransport.queuePages + 2) * 50
        let database = ScriptedCommunityDatabase(
            records: Self.leftovers(Self.hikeIDs(1...leftovers)) + Self.queued(Self.hikeIDs(9999...9999))
        )

        let queue = try await database.transport.reviewQueue()

        #expect(queue.hikes.map(\.submissionID) == Self.hikeIDs(9999...9999))
        #expect(!queue.mayHaveMore, "it was read to its end")
    }

    /// What bounds the cost of a queue of nothing but leftovers.
    @Test("a look stops at the ceiling, whatever the pages held")
    func ceilingBoundsLeftovers() async throws {
        let pages = CloudKitCommunityTransport.queuePageCeiling
        let missing = Self.hikeIDs(1...(pages * 50)).flatMap { ReviewQueueFixture.hike($0).suffix(1) }
        let database = ScriptedCommunityDatabase(records: missing + Self.queued(Self.hikeIDs(9999...9999)))

        let queue = try await database.transport.reviewQueue()

        #expect(queue.isEmpty)
        #expect(queue.mayHaveMore, "or the upload behind them would be missed without a word")
        #expect(queue.excluding(submissions: [Self.hikeIDs(1...1)[0]]).mayHaveMore)
        #expect(Self.noticePages(in: database) == Array(repeating: 50, count: pages))
    }

    /// A page with something on it counts, so a long queue that is thin in work
    /// costs no more than it did.
    @Test("pages that brought an entry are bounded on their own")
    func thinPagesAreBounded() async throws {
        let pages = CloudKitCommunityTransport.queuePages
        let records = (0...pages).flatMap { page in
            let first = page * 50 + 1
            return Self.queued(Self.hikeIDs(first...first)) + Self.leftovers(Self.hikeIDs((first + 1)...(first + 49)))
        }
        let database = ScriptedCommunityDatabase(records: records)

        let queue = try await database.transport.reviewQueue()

        #expect(Self.noticePages(in: database).count == pages)
        #expect(queue.mayHaveMore)
    }

    @Test("several notices for one upload make one row, on one page or on two")
    func oneRowAnUpload() async throws {
        let hike = Self.hikeIDs(1...1)[0], photos = Self.photoIDs(1...1)[0]
        let database = ScriptedCommunityDatabase(
            records: ReviewQueueFixture.hike(hike) + ReviewQueueFixture.photos(photos)
                + (1...60).map { ReviewQueueFixture.extraNotice($0, for: hike, of: .route) }
                + (1...3).map { ReviewQueueFixture.extraNotice(100 + $0, for: photos, of: .photos) }
                + Self.queued(Self.hikeIDs(2...2))
        )

        let queue = try await database.transport.reviewQueue()

        #expect(queue.hikes.map(\.submissionID) == Self.hikeIDs(1...2))
        #expect(queue.photographs.map(\.photoSubmissionID) == [photos])
        #expect(queue.hikes.first?.id == ReviewQueueFixture.noticeName(for: hike), "the oldest of them")
    }

    /// The first page settled that the account may read the queue, so a later
    /// one failing is not a refusal, and what was already found is real work.
    @Test("a later page that fails keeps what the earlier pages found")
    func laterFailureKeepsEarlierPages() async throws {
        let database = ScriptedCommunityDatabase(
            records: Self.queued(Self.hikeIDs(1...5))
                + Self.leftovers(Self.hikeIDs(6...50))
                + Self.queued(Self.hikeIDs(51...60))
        )
        database.refuseNoticePage(1, with: CKError(.networkFailure))

        let queue = try await database.transport.reviewQueue()

        #expect(queue.hikes.map(\.submissionID) == Self.hikeIDs(1...5))
        #expect(queue.mayHaveMore)
    }

    /// The first page is still the reviewer check: a refusal there is thrown,
    /// not turned into an empty queue. See ``CommunityReviewQueue/isReviewer``.
    @Test("a refused first page is still a refusal")
    func refusedFirstPageThrows() async throws {
        let database = ScriptedCommunityDatabase(records: Self.queued(Self.hikeIDs(1...3)))
        database.refuseNoticePage(0, with: CKError(.permissionFailure))

        await #expect(throws: CommunityFailure.notPermitted) {
            try await database.transport.reviewQueue()
        }
    }

    /// Paging reads more of the queue and nothing else: every query is of the
    /// notices or of a published type, never of a submission type, whose
    /// missing index is what keeps pending uploads from being listed.
    @Test("paging queries only the notices and the published types")
    func pagingQueriesNoSubmissionType() async throws {
        let database = ScriptedCommunityDatabase(
            records: Self.leftovers(Self.hikeIDs(1...50))
                + ReviewQueueFixture.photos(ReviewQueueFixture.uploadName(1_000_001))
                + Self.queued(Self.hikeIDs(51...51))
        )

        _ = try await database.transport.reviewQueue()

        let queried = Set(database.requests.compactMap { request -> String? in
            guard case .query(let recordType, _) = request else { return nil }
            return recordType
        })
        #expect(queried == [CommunitySchema.noticeType, CommunitySchema.listingType, CommunitySchema.contributionType])
    }

    /// Fifty entries would otherwise cost a request each, and the files of
    /// every one of them.
    @Test("a page costs each kind one fetch without its files, and one question of what is published")
    func onePageCostsOneFetchAKind() async throws {
        let hikes = Self.hikeIDs(1...3)
        let photographs = Self.photoIDs(1...2)
        let database = ScriptedCommunityDatabase(
            records: Self.queued(hikes) + photographs.flatMap { ReviewQueueFixture.photos($0) }
        )

        _ = try await database.transport.reviewQueue()

        // The two kinds are read at the same time, so in either order.
        let requests = database.requests
        #expect(requests.count == 5)
        for expected: ScriptedCommunityDatabase.Request in [
            .query(recordType: CommunitySchema.noticeType, resultsLimit: 50),
            .fetch(recordNames: hikes, desiredKeys: [
                CommunitySchema.Submission.title,
                CommunitySchema.Submission.authorName,
                CommunitySchema.Submission.trackDescription,
                CommunitySchema.Submission.hikeDate,
                CommunitySchema.Submission.distanceMeters,
                CommunitySchema.Submission.startLocation,
            ]),
            .query(recordType: CommunitySchema.listingType, resultsLimit: 50),
            .fetch(recordNames: photographs, desiredKeys: [
                CommunitySchema.PhotoSubmission.listing,
                CommunitySchema.PhotoSubmission.authorName,
                CommunitySchema.PhotoSubmission.takenOn,
                CommunitySchema.PhotoSubmission.location,
            ]),
            .query(recordType: CommunitySchema.contributionType, resultsLimit: 50),
        ] {
            #expect(requests.contains(expected))
        }
    }
}
