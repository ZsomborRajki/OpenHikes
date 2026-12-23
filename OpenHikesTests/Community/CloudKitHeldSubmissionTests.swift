//
//  CloudKitHeldSubmissionTests.swift
//  OpenHikesTests
//
//  When the server's answer means that an upload is gone. A hiker may forget
//  the upload on it, so every other answer has to throw.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Community: whether an upload is still there")
struct CloudKitHeldSubmissionTests {
    nonisolated private static let names = ["sub-1", "listing-sub-1", "contribution-sub-1"]

    @Test("an upload in the queue is there, asked for by name in one request")
    func queued() async throws {
        for records in [ReviewQueueFixture.hike("sub-1"), ReviewQueueFixture.photos("sub-1")] {
            let database = ScriptedReviewDatabase(records: records)

            #expect(try await CloudKitCommunityTransport.holdsSubmission("sub-1", in: database))
            #expect(database.requests == [.fetch(recordNames: Self.names)], "never a query, which can lag")
        }
    }

    @Test("publishing leaves the upload in place, so a hike just published is never gone")
    func published() async throws {
        let database = ScriptedReviewDatabase(records: ReviewQueueFixture.hike("sub-1"))
        let queue = try await CloudKitCommunityTransport.reviewQueue(in: database)
        _ = try await CloudKitCommunityTransport.publish(
            ReviewQueueFixture.stamped(try #require(queue.hikes.first)),
            in: database
        )

        #expect(try await CloudKitCommunityTransport.holdsSubmission("sub-1", in: database))
    }

    @Test("a published record without its submission is not nothing", arguments: names.dropFirst())
    func publishedAlone(name: String) async throws {
        let database = ScriptedReviewDatabase(records: [
            CKRecord(recordType: CommunitySchema.listingType, recordID: CKRecord.ID(recordName: name)),
        ])

        #expect(try await CloudKitCommunityTransport.holdsSubmission("sub-1", in: database))
    }

    @Test("a declined upload is gone")
    func declined() async throws {
        let database = ScriptedReviewDatabase(records: ReviewQueueFixture.hike("sub-1"))
        let queue = try await CloudKitCommunityTransport.reviewQueue(in: database)
        try await CloudKitCommunityTransport.decline(try #require(queue.hikes.first), in: database)

        #expect(try await !CloudKitCommunityTransport.holdsSubmission("sub-1", in: database))
    }

    /// `unknownItem` and a partial failure of nothing else are among them: for
    /// the whole request, neither is the server's word on this record.
    @Test("a request that failed is never read as gone", arguments: [
        CKError(.networkUnavailable), CKError(.networkFailure), CKError(.requestRateLimited),
        CKError(.serviceUnavailable), CKError(.zoneBusy), CKError(.permissionFailure),
        CKError(.notAuthenticated), CKError(.unknownItem),
        CKError.partialFailure(["sub-1": CKError(.unknownItem)]),
    ])
    func failedRequest(error: CKError) async throws {
        let database = ScriptedReviewDatabase()
        database.refuseFetches(with: error)

        await #expect(throws: CommunityFailure.self) {
            try await CloudKitCommunityTransport.holdsSubmission("sub-1", in: database)
        }
    }

    @Test("a time-out and a cancellation throw too")
    func timedOutOrCancelled() async throws {
        let database = ScriptedReviewDatabase()
        database.refuseFetches(with: URLError(.timedOut))
        await #expect(throws: CommunityFailure.self) {
            try await CloudKitCommunityTransport.holdsSubmission("sub-1", in: database)
        }

        database.refuseFetches(with: CKError(.operationCancelled))
        await #expect(throws: CancellationError.self) {
            try await CloudKitCommunityTransport.holdsSubmission("sub-1", in: database)
        }
    }

    /// Whichever of the names it is: the two that are missing do not speak for
    /// the one that was not answered.
    @Test("one record that failed on its own keeps the others from reading as gone", arguments: names, [
        CKError(.permissionFailure), CKError(.requestRateLimited), CKError(.operationCancelled),
    ])
    func failedItem(name: String, error: CKError) async throws {
        let database = ScriptedReviewDatabase()
        database.refuseFetch(of: name, with: error)

        await #expect(throws: (any Error).self) {
            try await CloudKitCommunityTransport.holdsSubmission("sub-1", in: database)
        }
    }

    @Test("a record the answer leaves out is not gone")
    func unansweredItem() async throws {
        let database = ScriptedReviewDatabase()
        database.leaveOut("sub-1")

        await #expect(throws: CommunityFailure.self) {
            try await CloudKitCommunityTransport.holdsSubmission("sub-1", in: database)
        }
    }
}
