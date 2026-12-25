//
//  CloudKitTakedownTests.swift
//  OpenHikesTests
//
//  What a reviewer's takedown does when one of its two deletes does not go
//  through. A hike and a set of contributed photographs go by one function, so
//  how it ends is asked once, whichever was taken down.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

@Suite("Review: taking down what was published")
struct CloudKitTakedownTests {
    /// What the transport answered, `nil` for a thrown `CancellationError`, and
    /// which records it was asked to delete, in the order it asked.
    private typealias Run = (answer: Result<CommunityTakedownOutcome, CommunityFailure>?, deleted: [String])

    /// What a reviewer's button calls, for a hike as for a set of photographs.
    private typealias Button<Published> = (Published) async throws -> CommunityTakedownOutcome?

    /// Every spelling a cancelled delete can arrive with.
    nonisolated private static let cancellations: [any Error] = [
        CancellationError(), URLError(.cancelled), CKError(.operationCancelled),
    ]

    /// Failures that are not a missing record, and what each reads as. A
    /// reference violation is here because it maps to the same failure as a
    /// missing record and is still not one.
    nonisolated private static let failures: [(any Error, CommunityFailure)] = [
        (CKError(.networkFailure), .unreachable),
        (CKError(.notAuthenticated), .notSignedIn),
        (CKError(.permissionFailure), .notPermitted),
        (CKError(.referenceViolation), .noLongerAvailable),
        (CKError(.quotaExceeded), .unavailable(CKError(.quotaExceeded).localizedDescription)),
        (URLError(.badURL), .unavailable(URLError(.badURL).localizedDescription)),
        (CommunityFailure.unreachable, .unreachable),
    ]

    private static func record(_ recordType: String, _ name: String) -> CKRecord {
        CKRecord(recordType: recordType, recordID: CKRecord.ID(recordName: name))
    }

    /// Takes down what was published as `published-1` from `submission-1`,
    /// against deletes that succeed unless told otherwise.
    ///
    /// - Parameters:
    ///   - published: What deleting the published record raises, if anything.
    ///   - submission: What deleting the submission raises, if anything.
    private static func takeDown(
        published: (any Error)? = nil,
        submission: (any Error)? = nil
    ) async throws -> Run {
        let database = ScriptedCommunityDatabase(records: [
            record(CommunitySchema.listingType, "published-1"),
            record(CommunitySchema.submissionType, "submission-1"),
        ])
        if let published { database.refuseDeletes(of: ["published-1"], with: published) }
        if let submission { database.refuseDeletes(of: ["submission-1"], with: submission) }
        do {
            let outcome = try await database.transport.takeDown(
                .route,
                published: "published-1",
                submissionID: "submission-1"
            )
            return (.success(outcome), database.deletions)
        } catch let failure as CommunityFailure {
            return (.failure(failure), database.deletions)
        } catch is CancellationError {
            return (nil, database.deletions)
        }
    }

    /// The published record goes first, so that a failure between the two leaves
    /// a submission nobody can find and not a hike that opens on nothing.
    @Test("a hike and a set of photographs each go by their own two records, the published one first")
    @MainActor
    func eachGoesByItsOwnRecords() async throws {
        let database = ScriptedCommunityDatabase(records: [
            Self.record(CommunitySchema.listingType, "listing-1"),
            Self.record(CommunitySchema.submissionType, "submission-1"),
            Self.record(CommunitySchema.contributionType, "contribution-1"),
            Self.record(CommunitySchema.photoSubmissionType, "photo-submission-1"),
        ])
        let queue = CommunityReviewQueue(transport: database.transport)
        let takeDownHike: Button<CommunityListing> = queue.takeDown
        let takeDownPhotos: Button<CommunityPhotoAttribution> = queue.takeDown

        #expect(try await takeDownHike(.stub(id: "listing-1", submissionID: "submission-1")) == .complete)
        #expect(database.deletions == ["listing-1", "submission-1"])

        database.forgetRequests()
        let photos = CommunityPhotoAttribution(
            contributionID: "contribution-1",
            photoSubmissionID: "photo-submission-1",
            credit: "Aino",
            authorID: "author-1"
        )
        #expect(try await takeDownPhotos(photos) == .complete)
        #expect(database.deletions == ["contribution-1", "photo-submission-1"])
    }

    /// Whoever sends a hike names its review notice, and the preview behind the
    /// review screen goes by that name beside a real submission.
    @Test("a pending hike whose notice is named as a curated route is not taken down")
    @MainActor
    func aNoticeNamedAsACuratedRouteIsRefused() async {
        let name = CommunityIdentity.curated(relationID: 1)
        let database = ScriptedCommunityDatabase(records: [
            Self.record(CommunitySchema.noticeType, name),
            Self.record(CommunitySchema.submissionType, "submission-1"),
        ])
        let queue = CommunityReviewQueue(transport: database.transport)
        var pending = CommunityPendingSubmission.stub()
        pending.id = name

        #expect(await queue.takeDown(pending.prospectiveListing) == nil)

        #expect(database.deletions.isEmpty)
        #expect(queue.outcomes.map(\.failure) == [.notPermitted], "and the reviewer is told")
    }

    /// Only a hike can be a curated route, however a record typed by hand is
    /// named.
    @Test("photographs published under such a name are still taken down")
    func photographsNamedAsACuratedRouteAreTakenDown() async throws {
        let name = CommunityIdentity.curated(relationID: 1)
        let database = ScriptedCommunityDatabase(records: [
            Self.record(CommunitySchema.contributionType, name),
            Self.record(CommunitySchema.photoSubmissionType, "photo-submission-1"),
        ])

        let outcome = try await database.transport.takeDown(
            .photos, published: name, submissionID: "photo-submission-1"
        )

        #expect(outcome == .complete)
        #expect(database.deletions == [name, "photo-submission-1"])
    }

    /// Nothing has been removed, so the whole takedown fails, and what is
    /// behind something still published is left alone.
    @Test("a failure before the first delete fails the whole takedown", arguments: failures)
    func failureBeforeAnythingIsRemoved(error: any Error, expected: CommunityFailure) async throws {
        let run = try await Self.takeDown(published: error)

        #expect(run.answer == .failure(expected))
        #expect(run.deleted == ["published-1"], "the submission is left alone")
    }

    /// Nothing was removed and nothing went wrong, so it is not a failure to
    /// report either.
    @Test("a cancelled first delete is a cancellation, and stops there", arguments: cancellations)
    func cancelledBeforeAnythingIsRemoved(error: any Error) async throws {
        let run = try await Self.takeDown(published: error)

        #expect(run.answer == nil, "thrown as a CancellationError")
        #expect(run.deleted == ["published-1"], "the submission is left alone")
    }

    /// The published record is gone for everybody. A throw would say that it is
    /// not, and a plain success would leave the submission behind for good.
    @Test("a failure after the unlisting says so instead of throwing or passing as done", arguments: failures)
    func failureAfterUnlisting(error: any Error, expected: CommunityFailure) async throws {
        let run = try await Self.takeDown(submission: error)

        #expect(run.answer == .success(.unlisted(cleanupFailure: expected)))
        #expect(run.deleted == ["published-1", "submission-1"])
    }

    /// Thrown, it would say that nothing was taken down.
    @Test("a cancelled second delete is still an unlisting", arguments: cancellations)
    func cancelledAfterUnlisting(error: any Error) async throws {
        let run = try await Self.takeDown(submission: error)

        let expected = CommunityFailure.unavailable(error.localizedDescription)
        #expect(run.answer == .success(.unlisted(cleanupFailure: expected)))
        #expect(run.deleted == ["published-1", "submission-1"])
    }

    /// What a second try meets once the first got as far as unlisting. That
    /// must not stop it before the submission.
    @Test("a retry that finds the published record gone still deletes the submission")
    func retryFinishesTheCleanup() async throws {
        let run = try await Self.takeDown(published: CKError(.unknownItem))

        #expect(run.answer == .success(.complete))
        #expect(run.deleted == ["published-1", "submission-1"])
    }

    @Test("a retry whose cleanup fails again is still an unlisting")
    func retryThatFailsAgain() async throws {
        let run = try await Self.takeDown(published: CKError(.unknownItem), submission: CKError(.networkFailure))

        #expect(run.answer == .success(.unlisted(cleanupFailure: .unreachable)))
        #expect(run.deleted == ["published-1", "submission-1"])
    }

    /// Two reviewers on one hike, or the same takedown run twice: records
    /// already gone are where the takedown was headed, whichever went first.
    @Test("records that are already gone are a finished takedown")
    func alreadyGoneIsDone() async throws {
        let submissionOnly = try await Self.takeDown(submission: CKError(.unknownItem))
        let both = try await Self.takeDown(published: CKError(.unknownItem), submission: CKError(.unknownItem))

        #expect(submissionOnly.answer == .success(.complete))
        #expect(both.answer == .success(.complete))
        #expect(both.deleted == ["published-1", "submission-1"])
    }

    /// CloudKit may spell a missing record as the error itself or as a partial
    /// failure that holds one. Which a single-record delete raises has not
    /// been observed, so both have to read as gone.
    @Test("a partial failure made only of missing records is read as already gone")
    func partialFailureOfMissingRecords() async throws {
        let run = try await Self.takeDown(published: CKError.partialFailure([0: CKError(.unknownItem)]))

        #expect(run.answer == .success(.complete))
        #expect(run.deleted == ["published-1", "submission-1"])
    }

    /// The other direction, so the tolerance cannot be written as "a partial
    /// failure is always fine": one real reason in it, or none at all, is a
    /// failure and stops before the submission.
    @Test(
        "a partial failure with anything else in it is a real failure",
        arguments: [
            [CKError.Code.unknownItem, .networkFailure],
            [.networkFailure],
            [],
        ]
    )
    func partialFailureWithAnythingElse(inside codes: [CKError.Code]) async throws {
        let errors = Dictionary(uniqueKeysWithValues: codes.enumerated().map { ($0.offset, CKError($0.element)) })
        let run = try await Self.takeDown(published: CKError.partialFailure(errors))

        guard case .failure(.unavailable) = run.answer else {
            Issue.record("A partial failure that is not only missing records should not be read as already gone.")
            return
        }
        #expect(run.deleted == ["published-1"], "the submission is left alone")
    }
}
