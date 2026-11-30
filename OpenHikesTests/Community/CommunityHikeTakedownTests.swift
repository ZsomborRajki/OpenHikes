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

    /// What the transport answered, and which records it was asked to delete,
    /// in the order it asked.
    private typealias Run = (answer: Result<CommunityTakedownOutcome, CommunityFailure>, deleted: [String])

    /// Takes ``hike`` down against deletes that succeed unless told
    /// otherwise.
    ///
    /// - Parameters:
    ///   - listingError: What deleting the listing raises, if anything.
    ///   - submissionError: What deleting the submission raises, if anything.
    private static func takeDown(
        listingError: CKError? = nil,
        submissionError: CKError? = nil
    ) async throws -> Run {
        let refusals = ["listing-1": listingError, "submission-1": submissionError].compactMapValues { $0 }
        var deleted: [String] = []
        do {
            let outcome = try await CloudKitCommunityTransport.takeDown(hike, deleting: { id in
                deleted.append(id.recordName)
                if let refusal = refusals[id.recordName] { throw refusal }
            })
            return (.success(outcome), deleted)
        } catch let failure as CommunityFailure {
            return (.failure(failure), deleted)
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
    @Test("a failure before the first delete fails the whole takedown")
    func failureBeforeAnythingIsRemoved() async throws {
        let run = try await Self.takeDown(listingError: CKError(.permissionFailure))

        #expect(run.answer == .failure(.notPermitted))
        #expect(run.deleted == ["listing-1"], "the submission is left alone")
    }

    /// The listing is gone, so the hike is off the map for everybody. It used
    /// to be logged and nothing more, so the screen played its success and
    /// left the author's route in the public database for good.
    @Test("a failure after the hike is unlisted says so instead of passing as done")
    func failureAfterUnlisting() async throws {
        let run = try await Self.takeDown(submissionError: CKError(.networkFailure))

        #expect(run.answer == .success(.unlisted(cleanupFailure: .unreachable)))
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

    /// Two reviewers on one hike, or the same takedown run twice: records
    /// already gone are where the takedown was headed.
    @Test("records that are already gone are a finished takedown")
    func alreadyGoneIsDone() async throws {
        let run = try await Self.takeDown(
            listingError: CKError(.unknownItem),
            submissionError: CKError(.unknownItem)
        )

        #expect(run.answer == .success(.complete))
    }
}

private extension CKError {
    /// `CKError` has no public initializer — the shape
    /// ``CommunityPhotoTakedownTests`` builds.
    init(_ code: Code) {
        self.init(_nsError: NSError(domain: CKErrorDomain, code: code.rawValue))
    }
}
