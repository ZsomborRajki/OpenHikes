//
//  CommunityPhotoTakedownTests.swift
//  OpenHikesTests
//
//  What a reviewer's takedown of contributed photographs does when one of its
//  two deletes does not go through.
//
//  The takedown is two deletes in a fixed order — the published
//  `CommunityPhotoContribution`, then the `CommunityPhotoSubmission` behind it
//  — and CloudKit has no way to make them one. So the ways it can end are the
//  ways the pair can stop part way, and each has to be told apart: a failure
//  before anything was removed, a failure after the photographs were already
//  off the hike, and a retry that meets a published record which is no longer
//  there.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

@Suite("Community photo takedown")
struct CommunityPhotoTakedownTests {
    /// The two records behind one published set of photographs.
    private static let photos = CommunityPhotoAttribution(
        contributionID: "contribution-1",
        photoSubmissionID: "submission-1",
        credit: "Aino",
        authorID: "author-1"
    )

    /// What the transport answered, `nil` for a thrown `CancellationError`, and
    /// which records it was asked to delete, in the order it asked.
    private typealias Run = (answer: Result<CommunityTakedownOutcome, CommunityFailure>?, deleted: [String])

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

    /// Takes ``photos`` down against deletes that succeed unless told
    /// otherwise.
    ///
    /// - Parameters:
    ///   - contribution: What deleting the published record raises, if
    ///     anything.
    ///   - submission: What deleting the submission raises, if anything.
    private static func takeDown(
        contribution: (any Error)? = nil,
        submission: (any Error)? = nil
    ) async throws -> Run {
        let database = ScriptedCommunityDatabase(records: [
            CKRecord(
                recordType: CommunitySchema.contributionType,
                recordID: CKRecord.ID(recordName: photos.contributionID)
            ),
            CKRecord(
                recordType: CommunitySchema.photoSubmissionType,
                recordID: CKRecord.ID(recordName: photos.photoSubmissionID)
            ),
        ])
        if let contribution { database.refuseDeletes(of: [photos.contributionID], with: contribution) }
        if let submission { database.refuseDeletes(of: [photos.photoSubmissionID], with: submission) }
        do {
            let outcome = try await database.transport.takeDown(
                .photos,
                published: photos.contributionID,
                submissionID: photos.photoSubmissionID
            )
            return (.success(outcome), database.deletions)
        } catch let failure as CommunityFailure {
            return (.failure(failure), database.deletions)
        } catch is CancellationError {
            return (nil, database.deletions)
        }
    }

    /// Both records go, and in the order the safety argument needs: the
    /// published one first, so a failure between the two leaves a submission
    /// nobody can reach rather than photographs on a hike pointing at nothing.
    @Test("both records are deleted, the published one first")
    func deletesTheListingThenTheSubmission() async throws {
        let run = try await Self.takeDown()

        #expect(run.answer == .success(.complete))
        #expect(run.deleted == [Self.photos.contributionID, Self.photos.photoSubmissionID])
    }

    /// Nothing has been removed, so this is the whole takedown failing: a
    /// throw, and a screen that changes nothing about what it draws. The
    /// submission is not touched either — deleting the record behind
    /// photographs that are still on the hike is the half-state the order
    /// exists to prevent.
    @Test("a failure before the first delete fails the whole takedown", arguments: failures)
    func failureBeforeAnythingIsRemoved(error: any Error, expected: CommunityFailure) async throws {
        let run = try await Self.takeDown(contribution: error)

        #expect(run.answer == .failure(expected))
        #expect(run.deleted == [Self.photos.contributionID], "the submission is left alone")
    }

    /// Nothing was removed and nothing went wrong, so it is not a failure to
    /// report either.
    @Test("a cancelled first delete is a cancellation, and stops there", arguments: cancellations)
    func cancelledBeforeAnythingIsRemoved(error: any Error) async throws {
        let run = try await Self.takeDown(contribution: error)

        #expect(run.answer == nil, "thrown as a CancellationError")
        #expect(run.deleted == [Self.photos.contributionID], "the submission is left alone")
    }

    /// The published record is gone, so the photographs are off the hike for
    /// everybody. A throw here would say they are not, and the gallery would
    /// go on drawing pictures the next open of the trail will not return.
    @Test("a failure after the photographs are unlisted says so instead of throwing", arguments: failures)
    func failureAfterUnlisting(error: any Error, expected: CommunityFailure) async throws {
        let run = try await Self.takeDown(submission: error)

        #expect(run.answer == .success(.unlisted(cleanupFailure: expected)))
        #expect(run.deleted == [Self.photos.contributionID, Self.photos.photoSubmissionID])
    }

    /// Thrown, it would say the photographs are still on the hike.
    @Test("a cancelled second delete is still an unlisting", arguments: cancellations)
    func cancelledAfterUnlisting(error: any Error) async throws {
        let run = try await Self.takeDown(submission: error)

        let expected = CommunityFailure.unavailable(error.localizedDescription)
        #expect(run.answer == .success(.unlisted(cleanupFailure: expected)))
        #expect(run.deleted == [Self.photos.contributionID, Self.photos.photoSubmissionID])
    }

    /// What a retry meets once the first attempt got as far as unlisting: the
    /// published record is not there. That used to end the retry before the
    /// submission was reached, so the cleanup could never be finished.
    @Test("a retry that finds the published record gone still deletes the submission")
    func retryFinishesTheCleanup() async throws {
        let run = try await Self.takeDown(contribution: CKError(.unknownItem))

        #expect(run.answer == .success(.complete))
        #expect(run.deleted == [Self.photos.contributionID, Self.photos.photoSubmissionID])
    }

    /// A retry is allowed to fail on the same thing again, and says the same
    /// true thing when it does: the photographs are off the hike.
    @Test("a retry whose cleanup fails again is still an unlisting")
    func retryThatFailsAgain() async throws {
        let run = try await Self.takeDown(contribution: CKError(.unknownItem), submission: CKError(.networkFailure))

        #expect(run.answer == .success(.unlisted(cleanupFailure: .unreachable)))
        #expect(run.deleted == [Self.photos.contributionID, Self.photos.photoSubmissionID])
    }

    /// Two reviewers on one set, or the same takedown run twice: the records
    /// are already where the takedown was headed, which is done and not a
    /// failure — whichever of the two was removed first.
    @Test("records that are already gone are a finished takedown")
    func alreadyGoneIsDone() async throws {
        let submissionOnly = try await Self.takeDown(submission: CKError(.unknownItem))
        let both = try await Self.takeDown(contribution: CKError(.unknownItem), submission: CKError(.unknownItem))

        #expect(submissionOnly.answer == .success(.complete))
        #expect(both.answer == .success(.complete))
        #expect(both.deleted == [Self.photos.contributionID, Self.photos.photoSubmissionID])
    }

    /// CloudKit may spell a missing record as the error itself or as a partial
    /// failure that holds one. Which a single-record delete raises has not
    /// been observed, so both have to read as gone.
    @Test("a partial failure made only of missing records is read as already gone")
    func partialFailureOfMissingRecords() async throws {
        let run = try await Self.takeDown(contribution: CKError.partialFailure([0: CKError(.unknownItem)]))

        #expect(run.answer == .success(.complete))
        #expect(run.deleted == [Self.photos.contributionID, Self.photos.photoSubmissionID])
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
        let run = try await Self.takeDown(contribution: CKError.partialFailure(errors))

        guard case .failure(.unavailable) = run.answer else {
            Issue.record("A partial failure that is not only missing records should not be read as already gone.")
            return
        }
        #expect(run.deleted == [Self.photos.contributionID], "the submission is left alone")
    }
}
