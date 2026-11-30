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
/// real queue read over ``ScriptedReviewDatabase``; no suite may reach the
/// public database.
@MainActor
@Suite("Review queue: cancellation")
struct CloudKitReviewQueueCancellationTests {
    /// Fifty published hikes whose notices were left behind, then real work,
    /// so a look needs a second page of notices to find any.
    private static func leftoversThenWork() -> [CKRecord] {
        let leftovers = (1...50).map { "hike-\($0)" }
        return leftovers.flatMap(ReviewQueueFixture.hike)
            + leftovers.map(ReviewQueueFixture.listing(publishing:))
            + ReviewQueueFixture.hike("hike-51")
    }

    @Test("CloudKit's cancellation of a later page is a cancellation, not a short queue")
    func cloudKitCancelledLaterPage() async throws {
        let database = ScriptedReviewDatabase(records: Self.leftoversThenWork())
        database.refuseNoticePage(1, with: CKError(.operationCancelled))

        await #expect(throws: CancellationError.self) {
            try await CloudKitCommunityTransport.reviewQueue(in: database)
        }
    }

    @Test("a cancelled fetch of the submissions is a cancellation, not a failure")
    func cancelledSubmissionFetch() async throws {
        let database = ScriptedReviewDatabase(records: ReviewQueueFixture.hike("hike-1"))
        database.refuseFetches(with: CancellationError())

        await #expect(throws: CancellationError.self) {
            try await CloudKitCommunityTransport.reviewQueue(in: database)
        }
    }

    @Test("a page that arrives after its task was cancelled fetches nothing it names")
    func cancelledWhileQueryWasOnTheWire() async throws {
        let database = ScriptedReviewDatabase(records: ReviewQueueFixture.hike("hike-1"))
        database.cancelDuringNoticeQueries()

        await #expect(throws: CancellationError.self) {
            try await Task { try await CloudKitCommunityTransport.reviewQueue(in: database) }.value
        }
        #expect(database.requests == [.query(recordType: CommunitySchema.noticeType, resultsLimit: 50)])
    }
}

private extension CKError {
    /// `CKError` has no public initializer, and a real one needs the service —
    /// the same shape ``CommunityFailureMappingTests`` builds.
    init(_ code: Code) {
        self.init(_nsError: NSError(domain: CKErrorDomain, code: code.rawValue))
    }
}
