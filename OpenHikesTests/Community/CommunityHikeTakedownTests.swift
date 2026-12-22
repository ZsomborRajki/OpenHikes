//
//  CommunityHikeTakedownTests.swift
//  OpenHikesTests
//
//  What a reviewer's takedown of a published hike does when one of its two
//  deletes does not go through (#1800).
//
//  The same two deletes in the same order as a contribution's takedown — the
//  `CommunityHike` listing, then the `CommunityHikeSubmission` behind it — so
//  the same ways to stop part way, told apart the same way. Driven through
//  ``CloudKitCommunityTransport/takeDown(_:deleting:)``, which takes the
//  delete as a closure because the real one is the public database, and a
//  suite must never reach it. ``CommunityPhotoTakedownTests`` holds the
//  spellings of an already-gone record that both share.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

@Suite("Community hike takedown")
struct CommunityHikeTakedownTests {
    /// The two records behind one published hike.
    private static let hike = CommunityListing.stub(id: "listing-1", submissionID: "submission-1")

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

    /// Takes `listing` down against deletes that succeed unless told
    /// otherwise.
    ///
    /// - Parameters:
    ///   - listing: What is taken down.
    ///   - listingError: What deleting the listing raises, if anything.
    ///   - submissionError: What deleting the submission raises, if anything.
    private static func takeDown(
        _ listing: CommunityListing = hike,
        listingError: (any Error)? = nil,
        submissionError: (any Error)? = nil
    ) async throws -> Run {
        let refusals = ["listing-1": listingError, "submission-1": submissionError].compactMapValues { $0 }
        var deleted: [String] = []
        do {
            let outcome = try await CloudKitCommunityTransport.takeDown(listing, deleting: { id in
                deleted.append(id.recordName)
                if let refusal = refusals[id.recordName] { throw refusal }
            })
            return (.success(outcome), deleted)
        } catch let failure as CommunityFailure {
            return (.failure(failure), deleted)
        } catch is CancellationError {
            return (nil, deleted)
        }
    }

    /// Both records go, the listing first, so a failure between the two
    /// leaves a submission nobody can reach rather than a listing pointing at
    /// nothing.
    @Test("both records are deleted, the listing first")
    func deletesTheListingThenTheSubmission() async throws {
        let run = try await Self.takeDown()

        #expect(run.answer == .success(.complete))
        #expect(run.deleted == ["listing-1", "submission-1"])
    }

    /// Nothing has been removed, so the whole takedown fails, and the
    /// submission behind a hike that is still listed is left alone.
    @Test("a failure before the first delete fails the whole takedown", arguments: failures)
    func failureBeforeAnythingIsRemoved(error: any Error, expected: CommunityFailure) async throws {
        let run = try await Self.takeDown(listingError: error)

        #expect(run.answer == .failure(expected))
        #expect(run.deleted == ["listing-1"], "the submission is left alone")
    }

    /// Nothing was removed and nothing went wrong, so it is not a failure to
    /// report either.
    @Test("a cancelled first delete is a cancellation, and stops there", arguments: cancellations)
    func cancelledBeforeAnythingIsRemoved(error: any Error) async throws {
        let run = try await Self.takeDown(listingError: error)

        #expect(run.answer == nil, "thrown as a CancellationError")
        #expect(run.deleted == ["listing-1"], "the submission is left alone")
    }

    /// The listing is gone, so the hike is off the map for everybody. It used
    /// to be logged and nothing more, so the screen played its success and
    /// left the author's route in the public database for good.
    @Test("a failure after the hike is unlisted says so instead of passing as done", arguments: failures)
    func failureAfterUnlisting(error: any Error, expected: CommunityFailure) async throws {
        let run = try await Self.takeDown(submissionError: error)

        #expect(run.answer == .success(.unlisted(cleanupFailure: expected)))
        #expect(run.deleted == ["listing-1", "submission-1"])
    }

    /// Thrown, it would say the hike is still listed.
    @Test("a cancelled second delete is still an unlisting", arguments: cancellations)
    func cancelledAfterUnlisting(error: any Error) async throws {
        let run = try await Self.takeDown(submissionError: error)

        let expected = CommunityFailure.unavailable(error.localizedDescription)
        #expect(run.answer == .success(.unlisted(cleanupFailure: expected)))
        #expect(run.deleted == ["listing-1", "submission-1"])
    }

    /// What a second take-down meets once the first got as far as unlisting:
    /// the listing is not there. That must not stop it before the submission.
    @Test("a retry that finds the listing gone still deletes the submission")
    func retryFinishesTheCleanup() async throws {
        let run = try await Self.takeDown(listingError: CKError(.unknownItem))

        #expect(run.answer == .success(.complete))
        #expect(run.deleted == ["listing-1", "submission-1"])
    }

    @Test("a retry whose cleanup fails again is still an unlisting")
    func retryThatFailsAgain() async throws {
        let run = try await Self.takeDown(
            listingError: CKError(.unknownItem),
            submissionError: CKError(.networkFailure)
        )

        #expect(run.answer == .success(.unlisted(cleanupFailure: .unreachable)))
        #expect(run.deleted == ["listing-1", "submission-1"])
    }

    /// A listing with no submission has nothing behind it to delete, so its
    /// unlisting, or finding it already unlisted, is the whole takedown.
    @Test("a listing with no submission is done once it is unlisted")
    func noSubmission() async throws {
        var listing = Self.hike
        listing.origin = .openStreetMap(relationID: 1, facts: CuratedTrailFacts(tags: [:], route: []))
        #expect(listing.submissionID == nil)

        let unlisted = try await Self.takeDown(listing)
        let alreadyGone = try await Self.takeDown(listing, listingError: CKError(.unknownItem))
        let refused = try await Self.takeDown(listing, listingError: CKError(.permissionFailure))

        #expect(unlisted.answer == .success(.complete))
        #expect(alreadyGone.answer == .success(.complete))
        #expect(refused.answer == .failure(.notPermitted))
        #expect([unlisted, alreadyGone, refused].map(\.deleted) == Array(repeating: ["listing-1"], count: 3))
    }

    /// Two reviewers on one hike, or the same takedown run twice: records
    /// already gone are where the takedown was headed, whichever went first.
    @Test("records that are already gone are a finished takedown")
    func alreadyGoneIsDone() async throws {
        let submissionOnly = try await Self.takeDown(submissionError: CKError(.unknownItem))
        let both = try await Self.takeDown(
            listingError: CKError(.unknownItem),
            submissionError: CKError(.unknownItem)
        )

        #expect(submissionOnly.answer == .success(.complete))
        #expect(both.answer == .success(.complete))
        #expect(both.deleted == ["listing-1", "submission-1"])
    }
}

nonisolated private extension CKError {
    /// `CKError` has no public initializer — the shape
    /// ``CommunityPhotoTakedownTests`` builds.
    init(_ code: Code) {
        self.init(_nsError: NSError(domain: CKErrorDomain, code: code.rawValue))
    }
}
