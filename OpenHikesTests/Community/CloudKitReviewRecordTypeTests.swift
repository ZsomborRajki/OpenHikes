//
//  CloudKitReviewRecordTypeTests.swift
//  OpenHikesTests
//
//  A review acts on uploads alone.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

/// Every record here has an upload's kind of name, so that its type is the only
/// thing that tells it from one. Listings of earlier builds have such names.
@MainActor
@Suite("Review: only an upload is reviewed or deleted")
struct CloudKitReviewRecordTypeTests {
    nonisolated private static let kinds: [CommunityUploadKind] = [.route, .photos]
    nonisolated private static let types = [
        CommunitySchema.listingType,
        CommunitySchema.contributionType,
        CommunitySchema.submissionType,
        CommunitySchema.photoSubmissionType,
        CommunitySchema.trailCellType,
        CommunitySchema.linkType,
    ]
    nonisolated private static let name = ReviewQueueFixture.uploadName(1)
    nonisolated private static let published = ReviewQueueFixture.uploadName(2)

    /// A record with what a queue row of either kind is read from.
    private static func record(ofType recordType: String, named name: String = name) -> CKRecord {
        let record = CKRecord(recordType: recordType, recordID: CKRecord.ID(recordName: name))
        record["title"] = "Pilis Ridge"
        record["listing"] = "listing-1"
        return record
    }

    private static func row(of kind: CommunityUploadKind) -> (CommunityPendingSubmission, CommunityPendingPhotos) {
        var hike = CommunityPendingSubmission.stub(submissionID: name)
        hike.id = "extra-1"
        var photos = CommunityPendingPhotos.stub()
        photos.id = "extra-1"
        photos.photoSubmissionID = name
        return (hike, photos)
    }

    @Test("a notice makes a row only for an upload of its own kind", arguments: kinds, types)
    func queueRows(of kind: CommunityUploadKind, naming recordType: String) async throws {
        let database = ScriptedCommunityDatabase(records: [
            Self.record(ofType: recordType),
            ReviewQueueFixture.extraNotice(1, for: Self.name, of: kind),
        ])

        let queue = try await database.transport.reviewQueue()

        #expect(queue.count == (recordType == kind.submissionType ? 1 : 0))
        #expect(database.deletions.isEmpty)
    }

    /// The review draws it whole, and publishing copies it.
    @Test("the hike a set of photographs names is bounded, and a real one is whole")
    func boundedTarget() async throws {
        let real = CommunitySchema.Listing.recordName(forSubmission: Self.published)
        let database = ScriptedCommunityDatabase(
            records: ReviewQueueFixture.photos(Self.name, onto: String(repeating: "a", count: 100_000))
                + ReviewQueueFixture.photos(Self.published, onto: real)
        )

        let targets = try await database.transport.reviewQueue().photographs.map(\.listingID)

        #expect(targets.map(\.count) == [256, real.count])
        #expect(targets.last == real)
    }

    @Test("declining deletes only an upload of its kind", arguments: kinds, types)
    func declines(_ kind: CommunityUploadKind, naming recordType: String) async throws {
        let database = ScriptedCommunityDatabase(records: [Self.record(ofType: recordType)])

        if recordType == kind.submissionType {
            try await database.transport.decline(kind, submissionID: Self.name)
            #expect(!database.contains(Self.name))
        } else {
            await #expect(throws: CommunityFailure.noLongerAvailable) {
                try await database.transport.decline(kind, submissionID: Self.name)
            }
            #expect(database.contains(Self.name))
            #expect(database.deletions.isEmpty)
        }
    }

    @Test("publishing, and striking photographs off, need an upload of the kind", arguments: kinds, types)
    func publishes(_ kind: CommunityUploadKind, naming recordType: String) async throws {
        guard recordType != kind.submissionType else { return }
        let database = ScriptedCommunityDatabase(records: [Self.record(ofType: recordType)])
        let (hike, photos) = Self.row(of: kind)

        await #expect(throws: CommunityFailure.noLongerAvailable) {
            switch kind {
            case .route: try await database.transport.publish(hike, reviewed: Fixture.ridgeRoute)
            case .photos: try await database.transport.publishPhotos(photos)
            }
        }
        await #expect(throws: CommunityFailure.noLongerAvailable) {
            try await database.transport.keepOnlyPhotos(
                [], of: kind, submissionID: Self.name, staging: try Scratch.folder()
            )
        }

        #expect(database.saved.isEmpty)
        #expect(!database.requests.contains { if case .modify = $0 { true } else { false } })
    }

    @Test("a takedown of something that is not published is refused whole", arguments: kinds, types)
    func takesDown(_ kind: CommunityUploadKind, naming recordType: String) async throws {
        guard recordType != kind.publishedType else { return }
        let database = ScriptedCommunityDatabase(records: [
            Self.record(ofType: recordType, named: Self.published),
            Self.record(ofType: kind.submissionType),
        ])

        await #expect(throws: CommunityFailure.notPermitted) {
            try await database.transport.takeDown(kind, published: Self.published, submissionID: Self.name)
        }

        #expect(database.deletions.isEmpty)
    }

    /// The published record has to go whatever it points at, or a listing that
    /// names the wrong thing could not be taken down at all.
    @Test("a takedown leaves a record alone that is not the upload behind it", arguments: kinds, types)
    func takedownLeavesOthers(_ kind: CommunityUploadKind, naming recordType: String) async throws {
        guard recordType != kind.submissionType else { return }
        let database = ScriptedCommunityDatabase(records: [
            Self.record(ofType: kind.publishedType, named: Self.published),
            Self.record(ofType: recordType),
        ])

        let outcome = try await database.transport.takeDown(
            kind, published: Self.published, submissionID: Self.name
        )

        #expect(outcome == .complete)
        #expect(database.deletions == [Self.published])
        #expect(database.contains(Self.name))
    }

    @Test("a type that cannot be asked for deletes nothing", arguments: kinds)
    func unansweredType(of kind: CommunityUploadKind) async throws {
        let database = ScriptedCommunityDatabase(records: [
            Self.record(ofType: kind.publishedType, named: Self.published),
            Self.record(ofType: kind.submissionType),
        ])
        database.refuseFetches(with: CKError(.networkFailure))

        await #expect(throws: CommunityFailure.unreachable) {
            try await database.transport.decline(kind, submissionID: Self.name)
        }
        await #expect(throws: CommunityFailure.unreachable) {
            try await database.transport.takeDown(kind, published: Self.published, submissionID: Self.name)
        }

        #expect(database.deletions.isEmpty)
    }
}
