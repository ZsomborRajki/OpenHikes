//
//  CloudKitReviewQueueCancellationTests.swift
//  OpenHikesTests
//
//  A look at the review queue that is cancelled part of the way through.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

/// A later page's failure keeps what the pages before it found, as real work
/// — see ``CloudKitReviewQueuePagingTests``. A cancellation is not a failure:
/// read as one, a reviewer who left the tab would be handed a short queue
/// that looks whole, and a request on the wire when they left would go on
/// spending the shared quota on the fetches its page names. These run the
/// real queue read over ``ScriptedCommunityDatabase``; no suite may reach the
/// public database.
@MainActor
@Suite("Review queue: cancellation")
struct CloudKitReviewQueueCancellationTests {
    /// Fifty published hikes whose notices were left behind, then real work,
    /// so a look needs a second page of notices to find any.
    private static func leftoversThenWork() -> [CKRecord] {
        let leftovers = (1...50).map(ReviewQueueFixture.uploadName)
        return leftovers.flatMap(ReviewQueueFixture.hike)
            + leftovers.map(ReviewQueueFixture.listing(publishing:))
            + ReviewQueueFixture.hike(ReviewQueueFixture.uploadName(51))
    }

    @Test("CloudKit's cancellation of a later page is a cancellation, not a short queue")
    func cloudKitCancelledLaterPage() async throws {
        let database = ScriptedCommunityDatabase(records: Self.leftoversThenWork())
        database.refuseNoticePage(1, with: CKError(.operationCancelled))

        await #expect(throws: CancellationError.self) {
            try await database.transport.reviewQueue()
        }
    }

    @Test("a cancelled fetch of the submissions is a cancellation, not a failure")
    func cancelledSubmissionFetch() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.hike(ReviewQueueFixture.uploadName(1)))
        database.refuseFetches(with: CancellationError())

        await #expect(throws: CancellationError.self) {
            try await database.transport.reviewQueue()
        }
    }

    @Test("a page that arrives after its task was cancelled fetches nothing it names")
    func cancelledWhileQueryWasOnTheWire() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.hike(ReviewQueueFixture.uploadName(1)))
        database.cancelDuringNoticeQueries()

        await #expect(throws: CancellationError.self) {
            try await Task { try await database.transport.reviewQueue() }.value
        }
        #expect(database.requests == [.query(recordType: CommunitySchema.noticeType, resultsLimit: 50)])
    }
}
