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
    nonisolated private static let upload = ReviewQueueFixture.uploadName(1)
    nonisolated private static let names = [upload, "listing-\(upload)", "contribution-\(upload)"]

    @Test("an upload in the queue is there, asked for by name in one request")
    func queued() async throws {
        for records in [ReviewQueueFixture.hike(Self.upload), ReviewQueueFixture.photos(Self.upload)] {
            let database = ScriptedCommunityDatabase(records: records)

            #expect(try await database.transport.holdsSubmission(Self.upload))
            #expect(
                database.requests == [.fetch(recordNames: Self.names, desiredKeys: [])],
                "never a query, which can lag"
            )
        }
    }

    @Test("publishing leaves the upload in place, so a hike just published is never gone")
    func published() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.hike(Self.upload))
        let queue = try await database.transport.reviewQueue()
        let row = ReviewQueueFixture.stamped(try #require(queue.hikes.first))
        try await database.transport.publish(row, reviewed: Fixture.ridgeRoute)

        #expect(try await database.transport.holdsSubmission(Self.upload))
    }

    @Test("a published record without its submission is not nothing", arguments: names.dropFirst())
    func publishedAlone(name: String) async throws {
        let database = ScriptedCommunityDatabase(records: [
            CKRecord(recordType: CommunitySchema.listingType, recordID: CKRecord.ID(recordName: name)),
        ])

        #expect(try await database.transport.holdsSubmission(Self.upload))
    }

    @Test("a declined upload is gone")
    func declined() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.hike(Self.upload))
        try await database.transport.decline(.route, submissionID: Self.upload)

        #expect(try await !database.transport.holdsSubmission(Self.upload))
    }

    /// `unknownItem` and a partial failure of nothing else are among them: for
    /// the whole request, neither is the server's word on this record.
    @Test("a request that failed is never read as gone", arguments: [
        CKError(.networkUnavailable), CKError(.networkFailure), CKError(.requestRateLimited),
        CKError(.serviceUnavailable), CKError(.zoneBusy), CKError(.permissionFailure),
        CKError(.notAuthenticated), CKError(.unknownItem),
        CKError.partialFailure([upload: CKError(.unknownItem)]),
    ])
    func failedRequest(error: CKError) async throws {
        let database = ScriptedCommunityDatabase()
        database.refuseFetches(with: error)

        await #expect(throws: CommunityFailure.self) {
            try await database.transport.holdsSubmission(Self.upload)
        }
    }

    @Test("a time-out and a cancellation throw too")
    func timedOutOrCancelled() async throws {
        let database = ScriptedCommunityDatabase()
        database.refuseFetches(with: URLError(.timedOut))
        await #expect(throws: CommunityFailure.self) {
            try await database.transport.holdsSubmission(Self.upload)
        }

        database.refuseFetches(with: CKError(.operationCancelled))
        await #expect(throws: CancellationError.self) {
            try await database.transport.holdsSubmission(Self.upload)
        }
    }

    /// Whichever of the names it is: the two that are missing do not speak for
    /// the one that was not answered.
    @Test("one record that failed on its own keeps the others from reading as gone", arguments: names, [
        CKError(.permissionFailure), CKError(.requestRateLimited), CKError(.operationCancelled),
    ])
    func failedItem(name: String, error: CKError) async throws {
        let database = ScriptedCommunityDatabase()
        database.refuseFetch(of: name, with: error)

        await #expect(throws: (any Error).self) {
            try await database.transport.holdsSubmission(Self.upload)
        }
    }

    @Test("a record the answer leaves out is not gone")
    func unansweredItem() async throws {
        let database = ScriptedCommunityDatabase()
        database.leaveOut(Self.upload)

        await #expect(throws: CommunityFailure.self) {
            try await database.transport.holdsSubmission(Self.upload)
        }
    }
}
