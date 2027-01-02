//
//  CloudKitGoneSubmissionTests.swift
//  OpenHikesTests
//
//  A review still open on a submission that another reviewer has dealt with.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

/// A publication names its submission without depending on it, so one saved
/// after the submission is deleted is live, and opens for nobody.
@MainActor
@Suite("Review: publishing a submission that may be gone")
struct CloudKitGoneSubmissionTests {
    private static let upload = ReviewQueueFixture.uploadName(1)
    /// What can come back in place of the submission. `nil` is an answer that
    /// leaves it out.
    nonisolated private static let noAnswers: [(error: CKError?, expected: CommunityFailure)] = [
        (CKError(.permissionFailure), .notPermitted),
        (CKError(.networkFailure), .unreachable),
        (nil, .unavailable(CKError(.internalError).localizedDescription)),
    ]

    /// ``upload`` queued as `kind`, and what *Publish* does on a review of it
    /// that is open already.
    private static func openReview(
        of kind: CommunityUploadKind
    ) async throws -> (database: ScriptedCommunityDatabase, publish: () async throws -> Void) {
        let database = ScriptedCommunityDatabase(
            records: kind == .route ? ReviewQueueFixture.hike(upload) : ReviewQueueFixture.photos(upload)
        )
        let queue = try await database.transport.reviewQueue()
        database.forgetRequests()
        switch kind {
        case .route:
            let row = ReviewQueueFixture.stamped(try #require(queue.hikes.first))
            return (database, { try await database.transport.publish(row, reviewed: Fixture.ridgeRoute) })
        case .photos:
            let row = ReviewQueueFixture.stamped(try #require(queue.photographs.first))
            return (database, { try await database.transport.publishPhotos(row) })
        }
    }

    @Test("what another reviewer has declined is not published", arguments: [CommunityUploadKind.route, .photos])
    func declinedElsewhere(kind: CommunityUploadKind) async throws {
        let (database, publish) = try await Self.openReview(of: kind)
        try await database.transport.decline(kind, submissionID: Self.upload)

        await #expect(throws: CommunityFailure.noLongerAvailable) { try await publish() }

        #expect(database.saved.isEmpty)
        #expect(try await database.transport.reviewQueue().isEmpty, "and the queue has no row for it")
    }

    /// The first attempt was published, so the second is about a hike that has
    /// been public and was taken off again.
    @Test(
        "a publish repeated after a lost answer does not undo a takedown",
        arguments: [CommunityUploadKind.route, .photos]
    )
    func takenDownElsewhere(kind: CommunityUploadKind) async throws {
        let (database, publish) = try await Self.openReview(of: kind)
        database.loseAnswer(toNextSaveOf: kind.publishedType)
        await #expect(throws: CommunityFailure.unreachable) { try await publish() }
        let published = kind.publishedName(forSubmission: Self.upload)
        #expect(database.contains(published), "the first attempt landed")
        let takedown = try await database.transport.takeDown(kind, published: published, submissionID: Self.upload)
        #expect(takedown == .complete, "with a submission left behind, it could still be published")

        await #expect(throws: CommunityFailure.noLongerAvailable) { try await publish() }

        #expect(database.recordNames(of: kind.publishedType).isEmpty)
    }

    @Test(
        "a publish that cannot find out saves nothing, and does not say that the submission is gone",
        arguments: [CommunityUploadKind.route, .photos],
        noAnswers
    )
    func unanswered(kind: CommunityUploadKind, answer: (error: CKError?, expected: CommunityFailure)) async throws {
        let (database, publish) = try await Self.openReview(of: kind)
        if let error = answer.error {
            database.refuseFetch(of: Self.upload, with: error)
        } else {
            database.leaveOut(Self.upload)
        }

        await #expect(throws: answer.expected) { try await publish() }

        #expect(database.saved.isEmpty)
        #expect(database.contains(ReviewQueueFixture.noticeName(for: Self.upload)), "the queue entry stays")
    }

    @Test("the question is one record by its name, without its files", arguments: [CommunityUploadKind.route, .photos])
    func whatIsAsked(kind: CommunityUploadKind) async throws {
        let (database, publish) = try await Self.openReview(of: kind)

        try await publish()

        // The fixture's hike has no outline, so its route's is written.
        let isHike = kind == .route
        let keys = [kind.smallField] + (isHike ? [CommunitySchema.Submission.routeOutline] : [])
        let edit: [ScriptedCommunityDatabase.Request] = isHike
            ? [.modify(saving: [Self.upload], deleting: [], savePolicy: .changedKeys, atomically: true)] : []
        #expect(database.requests == [.fetch(recordNames: [Self.upload], desiredKeys: keys)] + edit + [
            .save(recordType: kind.publishedType),
            .delete(recordName: ReviewQueueFixture.noticeName(for: Self.upload)),
        ])
    }
}
