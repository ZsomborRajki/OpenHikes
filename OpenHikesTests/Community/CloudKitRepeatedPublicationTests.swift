//
//  CloudKitRepeatedPublicationTests.swift
//  OpenHikesTests
//
//  A reviewer's second decision after the answer to the first was lost.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

/// A publication whose answer never arrived has usually landed, and the review
/// screen says it failed and invites another try. Whatever is pressed next has
/// to end with one published record, or with none after a decline: two share
/// one submission, so taking one down leaves the other failing for everybody.
///
/// These run the real publications and the real declines over
/// ``ScriptedCommunityDatabase``. No suite may reach the public database.
@MainActor
@Suite("Review: a decision repeated after a lost answer")
struct CloudKitRepeatedPublicationTests {
    private static let hike = ReviewQueueFixture.uploadName(1)
    private static let photos = ReviewQueueFixture.uploadName(2)
    private static let listing = CommunitySchema.Listing.recordName(forSubmission: hike)
    private static let contribution = CommunitySchema.Contribution.recordName(forSubmission: photos)
    private static let upload = ReviewQueueFixture.uploadName(3)
    /// A missing record, and a refusal beside it.
    nonisolated private static let mixedAnswer = CKError.partialFailure([
        0: CKError(.unknownItem), 1: CKError(.permissionFailure),
    ])

    private static func queuedHike(in database: ScriptedCommunityDatabase) async throws -> CommunityPendingSubmission {
        let queue = try await database.transport.reviewQueue()
        return ReviewQueueFixture.stamped(try #require(queue.hikes.first))
    }

    private static func queuedPhotos(in database: ScriptedCommunityDatabase) async throws -> CommunityPendingPhotos {
        let queue = try await database.transport.reviewQueue()
        return ReviewQueueFixture.stamped(try #require(queue.photographs.first))
    }

    /// ``upload``, waiting for review as `kind`.
    private static func database(queueing kind: CommunityUploadKind) -> ScriptedCommunityDatabase {
        ScriptedCommunityDatabase(
            records: kind == .route ? ReviewQueueFixture.hike(upload) : ReviewQueueFixture.photos(upload)
        )
    }

    /// A record of another submission's, or of nothing's, under `name`.
    private static func stranger(named name: String, ofType recordType: String) -> CKRecord {
        CKRecord(recordType: recordType, recordID: CKRecord.ID(recordName: name))
    }

    // MARK: - Publishing again

    @Test("publishing a hike again after a lost answer leaves one listing")
    func hikePublishedOnce() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.hike(Self.hike))
        let row = try await Self.queuedHike(in: database)
        database.loseAnswer(toNextSaveOf: CommunitySchema.listingType)

        await #expect(throws: CommunityFailure.unreachable) {
            try await database.transport.publish(row, reviewed: Fixture.ridgeRoute)
        }
        #expect(database.recordNames(of: CommunitySchema.listingType).count == 1, "the first attempt landed")
        try await database.transport.publish(row, reviewed: Fixture.ridgeRoute)

        #expect(database.recordNames(of: CommunitySchema.listingType) == [Self.listing])
        let published = try #require(database.record(named: Self.listing).flatMap(CommunityListing.init(record:)))
        #expect(published.submissionID == Self.hike)
        #expect(published.title == row.title)
        #expect(published.authorName == row.authorName)
        #expect(published.origin.blockableAuthorID == row.authorID)
        #expect(!database.contains(ReviewQueueFixture.noticeName(for: Self.hike)), "the queue entry went with it")
    }

    @Test("publishing photographs again after a lost answer leaves one set")
    func photosPublishedOnce() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.photos(Self.photos))
        var row = try await Self.queuedPhotos(in: database)
        row.photoCount = 3
        database.loseAnswer(toNextSaveOf: CommunitySchema.contributionType)

        await #expect(throws: CommunityFailure.unreachable) {
            try await database.transport.publishPhotos(row)
        }
        row.photoCount = 2
        try await database.transport.publishPhotos(row)

        #expect(database.recordNames(of: CommunitySchema.contributionType) == [Self.contribution])
        let live = try #require(database.record(named: Self.contribution))
        let published = try #require(CloudKitCommunityTransport.ContributionRecord(record: live))
        #expect(published.photoSubmissionID == Self.photos)
        #expect(published.authorName == row.authorName)
        #expect(live[CommunitySchema.Contribution.photoCount] as? Int64 == 2, "one was struck off in between")
        #expect(live[CommunitySchema.Contribution.listing] as? String == row.listingID)
        #expect(!database.contains(ReviewQueueFixture.noticeName(for: Self.photos)))
    }

    @Test("a title corrected between two attempts is the one that is live")
    func correctionReachesTheLiveListing() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.hike(Self.hike))
        var row = try await Self.queuedHike(in: database)
        database.loseAnswer(toNextSaveOf: CommunitySchema.listingType)
        _ = try? await database.transport.publish(row, reviewed: Fixture.ridgeRoute)

        row.title = "Corrected"
        row.photoCount = 2
        try await database.transport.publish(row, reviewed: Fixture.ridgeRoute)

        let live = try #require(database.record(named: Self.listing))
        #expect(live[CommunitySchema.Listing.title] as? String == "Corrected")
        #expect(live[CommunitySchema.Listing.photoCount] as? Int64 == 2)
        #expect(live[CommunitySchema.Listing.authorID] as? String == row.authorID)
    }

    // MARK: - What is not "already published"

    @Test("a refused save is a refusal, though the listing is there")
    func refusalIsNotSuccess() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.hike(Self.hike))
        let row = try await Self.queuedHike(in: database)
        database.loseAnswer(toNextSaveOf: CommunitySchema.listingType)
        _ = try? await database.transport.publish(row, reviewed: Fixture.ridgeRoute)
        database.refuseSaves(of: CommunitySchema.listingType, with: CKError(.permissionFailure))

        await #expect(throws: CommunityFailure.notPermitted) {
            try await database.transport.publish(row, reviewed: Fixture.ridgeRoute)
        }
        #expect(database.contains(ReviewQueueFixture.noticeName(for: Self.hike)), "the queue entry stays")
    }

    @Test(
        "a record of that name that is not this submission's is not a publication of it",
        arguments: [CommunitySchema.listingType, CommunitySchema.submissionType]
    )
    func strangerIsNotSuccess(ofType recordType: String) async throws {
        let stranger = Self.stranger(named: Self.listing, ofType: recordType)
        // The other hike's listing, or this hike named by the wrong type.
        let named = recordType == CommunitySchema.listingType ? ReviewQueueFixture.uploadName(4) : Self.hike
        stranger[CommunitySchema.Listing.submission] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: named),
            action: .none
        )
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.hike(Self.hike) + [stranger])
        let row = try await Self.queuedHike(in: database)

        await #expect(throws: CommunityFailure.self) {
            try await database.transport.publish(row, reviewed: Fixture.ridgeRoute)
        }
        #expect(database.contains(ReviewQueueFixture.noticeName(for: Self.hike)), "the queue entry stays")

        try await database.transport.decline(.route, submissionID: Self.hike)
        #expect(database.contains(Self.listing), "declining takes down only what is this submission's")
        #expect(!database.contains(Self.hike))
    }

    // MARK: - Declining after a lost answer

    @Test("declining a hike after a lost answer leaves no listing behind")
    func declineTakesTheListing() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.hike(Self.hike))
        let row = try await Self.queuedHike(in: database)
        database.loseAnswer(toNextSaveOf: CommunitySchema.listingType)
        _ = try? await database.transport.publish(row, reviewed: Fixture.ridgeRoute)
        database.forgetRequests()

        try await database.transport.decline(.route, submissionID: Self.hike)

        #expect(database.requests == [
            .fetch(recordNames: [Self.hike], desiredKeys: []),
            .fetch(recordNames: [Self.listing], desiredKeys: [CommunitySchema.Listing.submission]),
            .delete(recordName: Self.listing),
            .delete(recordName: Self.hike),
        ])
        #expect(database.recordNames(of: CommunitySchema.listingType).isEmpty)
    }

    @Test("declining photographs after a lost answer leaves no published set behind")
    func declineTakesTheContribution() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.photos(Self.photos))
        let row = try await Self.queuedPhotos(in: database)
        database.loseAnswer(toNextSaveOf: CommunitySchema.contributionType)
        _ = try? await database.transport.publishPhotos(row)
        database.forgetRequests()

        try await database.transport.decline(.photos, submissionID: Self.photos)

        #expect(database.requests == [
            .fetch(recordNames: [Self.photos], desiredKeys: []),
            .fetch(recordNames: [Self.contribution], desiredKeys: [CommunitySchema.Contribution.photoSubmission]),
            .delete(recordName: Self.contribution),
            .delete(recordName: Self.photos),
        ])
        #expect(database.recordNames(of: CommunitySchema.contributionType).isEmpty)
        #expect(!database.contains(Self.photos))
    }

    @Test("declining what was never published deletes the submission alone")
    func ordinaryDecline() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.hike(Self.hike))

        try await database.transport.decline(.route, submissionID: Self.hike)

        #expect(database.requests == [
            .fetch(recordNames: [Self.hike], desiredKeys: []),
            .fetch(recordNames: [Self.listing], desiredKeys: [CommunitySchema.Listing.submission]),
            .delete(recordName: Self.hike),
        ])
        #expect(!database.contains(Self.hike))
    }

    @Test("a decline that cannot take the listing down, or look for it, keeps the submission")
    func declineStopsBeforeTheSubmission() async throws {
        let database = ScriptedCommunityDatabase(records: ReviewQueueFixture.hike(Self.hike))
        let row = try await Self.queuedHike(in: database)
        try await database.transport.publish(row, reviewed: Fixture.ridgeRoute)
        database.refuseDeletes(of: [Self.listing], with: CKError(.networkFailure))

        await #expect(throws: CommunityFailure.unreachable) {
            try await database.transport.decline(.route, submissionID: Self.hike)
        }
        database.refuseFetches(with: CKError(.networkFailure))
        await #expect(throws: CommunityFailure.unreachable) {
            try await database.transport.decline(.route, submissionID: Self.hike)
        }

        #expect(database.contains(Self.hike), "the listing still has its route")
    }

    @Test(
        "a decline that is told nothing about a publication keeps the submission",
        arguments: [CommunityUploadKind.route, .photos]
    )
    func declineToldNothing(of kind: CommunityUploadKind) async {
        let database = Self.database(queueing: kind)
        database.leaveOut(kind.publishedName(forSubmission: Self.upload))

        await #expect(throws: CommunityFailure.unavailable(CKError(.internalError).localizedDescription)) {
            try await database.transport.decline(kind, submissionID: Self.upload)
        }

        #expect(database.contains(Self.upload))
    }

    // MARK: - Declining what is already gone

    @Test("a submission that is already gone counts as declined", arguments: [CommunityUploadKind.route, .photos])
    func declinedTwice(kind: CommunityUploadKind) async throws {
        let database = Self.database(queueing: kind)

        try await database.transport.decline(kind, submissionID: Self.upload)
        try await database.transport.decline(kind, submissionID: Self.upload)

        #expect(database.deletions == [Self.upload], "the second is told that there is nothing to delete")
    }

    /// Deleted between the question and the delete, in each way the server may
    /// say so.
    @Test("a submission that goes as it is declined counts as declined", arguments: [
        CKError(.unknownItem), CKError.partialFailure([0: CKError(.unknownItem)]),
    ])
    func declinedElsewhereMeanwhile(answer: CKError) async throws {
        let database = Self.database(queueing: .route)
        database.refuseDeletes(of: [Self.upload], with: answer)

        try await database.transport.decline(.route, submissionID: Self.upload)

        #expect(database.deletions == [Self.upload])
    }

    @Test("declining again after a decline whose answer was lost", arguments: [CommunityUploadKind.route, .photos])
    func declineAfterALostDecline(of kind: CommunityUploadKind) async throws {
        let database = Self.database(queueing: kind)
        database.loseAnswer(toNextDeleteOf: Self.upload)

        await #expect(throws: CommunityFailure.unreachable) {
            try await database.transport.decline(kind, submissionID: Self.upload)
        }
        #expect(!database.contains(Self.upload), "the first attempt landed")
        try await database.transport.decline(kind, submissionID: Self.upload)
    }

    /// A reference violation reads as the same failure as a missing record, and
    /// is not one.
    @Test("any other answer to a decline is a failure", arguments: [CommunityUploadKind.route, .photos], [
        (CKError(.permissionFailure), CommunityFailure.notPermitted),
        (CKError(.networkFailure), .unreachable),
        (CKError(.referenceViolation), .noLongerAvailable),
        (mixedAnswer, .unavailable(mixedAnswer.localizedDescription)),
    ])
    func declineRefused(of kind: CommunityUploadKind, answer: (error: CKError, expected: CommunityFailure)) async {
        let database = Self.database(queueing: kind)
        database.refuseDeletes(of: [Self.upload], with: answer.error)

        await #expect(throws: answer.expected) {
            try await database.transport.decline(kind, submissionID: Self.upload)
        }
    }
}
