//
//  CommunityFailureMappingTests.swift
//  OpenHikesTests
//
//  Which CloudKit error becomes which ``CommunityFailure``. What is held is the
//  grouping: a code on the wrong branch tells a hiker to try again when they
//  have to sign in, or to sign in when they only have to wait.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

@Suite("Community failure mapping")
struct CommunityFailureMappingTests {
    /// The transport refuses an empty route or a signed-out account itself, and
    /// those pass through the same `catch`.
    @Test(
        "a failure the app raised is not translated again",
        arguments: [
            CommunityFailure.nothingToShare,
            .notSignedIn,
            .noLongerAvailable,
            .notPermitted,
            .submissionGone,
            .unreachable,
            .uploadGone,
            .uploadNeverArrived,
            .unavailable("already said"),
        ]
    )
    func ownFailuresPassThrough(failure: CommunityFailure) {
        #expect(
            CloudKitCommunityTransport.failure(from: failure, while: "submitting") == failure
        )
    }

    @Test(
        "the retryable conditions all become one unreachable",
        arguments: [
            CKError.Code.networkFailure,
            .networkUnavailable,
            .requestRateLimited,
            .serviceUnavailable,
            .zoneBusy,
        ]
    )
    func retryableConditionsAreUnreachable(code: CKError.Code) {
        #expect(
            CloudKitCommunityTransport.failure(from: CKError(code), while: "browsing")
                == .unreachable
        )
    }

    /// A managed account with iCloud restricted is not signed out, but it
    /// cannot write to the public database either.
    @Test(
        "an absent or restricted account asks the hiker to sign in",
        arguments: [CKError.Code.notAuthenticated, .managedAccountRestricted]
    )
    func missingAccountIsNotSignedIn(code: CKError.Code) {
        #expect(
            CloudKitCommunityTransport.failure(from: CKError(code), while: "submitting")
                == .notSignedIn
        )
    }

    /// A list is a snapshot: a reviewer can take a hike down between the page
    /// arriving and the tap.
    @Test("a record that has gone reads as no longer available")
    func unknownItemIsNoLongerAvailable() {
        #expect(
            CloudKitCommunityTransport.failure(from: CKError(.unknownItem), while: "opening")
                == .noLongerAvailable
        )
    }

    /// Saving a notice whose submission has been deleted. That the server
    /// answers it with a reference violation, and not with a missing item, is
    /// assumed and not yet observed (*Rules that hold it up* in `AGENTS.md`).
    /// Read as anything else, the hike would be offered the same retry forever.
    @Test("a reference to a record that has gone reads as no longer available")
    func referenceViolationIsNoLongerAvailable() {
        #expect(
            CloudKitCommunityTransport.failure(from: CKError(.referenceViolation), while: "queueing")
                == .noLongerAvailable
        )
    }

    /// The community list's way back is not the review queue's, and what is gone
    /// there may be photographs.
    @Test("a reviewer is told that the submission has gone, and the rest as it is")
    func aGoneSubmissionHasItsOwnWords() {
        #expect(CommunityFailure.noLongerAvailable.aboutSubmission == .submissionGone)
        for failure in [CommunityFailure.unreachable, .notPermitted, .unavailable("already said")] {
            #expect(failure.aboutSubmission == failure)
        }
    }

    /// Every request but a reviewer's reads a type `_world` may read or creates
    /// one `_icloud` may create, so there this code means a mistake in the
    /// schema's grants
    /// (``CloudKitCommunityTransport/hikerWriteFailure(from:while:)``).
    @Test("the server refusing a reviewer reads as not permitted")
    func permissionFailureIsNotPermitted() {
        #expect(
            CloudKitCommunityTransport.failure(from: CKError(.permissionFailure), while: "publishing")
                == .notPermitted
        )
    }

    /// A full quota is not among the retryable codes: waiting does not empty
    /// it.
    @Test(
        "an unclassified CloudKit error keeps its diagnostic",
        arguments: [CKError.Code.quotaExceeded, .badContainer, .incompatibleVersion]
    )
    func unclassifiedCloudKitErrorsCarryTheirDescription(code: CKError.Code) {
        let error = CKError(code)
        #expect(
            CloudKitCommunityTransport.failure(from: error, while: "submitting")
                == .unavailable(error.localizedDescription)
        )
    }

    /// Staging writes files before anything is uploaded, so a full disk reaches
    /// the same `catch`, and its code must not be read as a `CKError`'s.
    @Test("an error from outside CloudKit keeps its own description")
    func nonCloudKitErrorsCarryTheirDescription() {
        let error = NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileWriteOutOfSpaceError,
            userInfo: [NSLocalizedDescriptionKey: "The disk is full."]
        )

        #expect(
            CloudKitCommunityTransport.failure(from: error, while: "staging")
                == .unavailable(error.localizedDescription)
        )
    }

    /// A screen meets these only as a ``CommunityFailure``.
    @Test(
        "an error only the log names is told to the hiker in the app's own words",
        arguments: [
            TrailGraphProviderError.aborted("runtime error: Query timed out"),
            TrailGraphProviderError.malformedGraph("not JSON"),
            TrailGraphProviderError.server(statusCode: 504),
            CommonsPhotoFailure.refused(code: "badvalue"),
            CuratedElevationFailure.unreachable,
        ] as [any LogOnlyError]
    )
    func logOnlyErrorsReadAsUnknown(error: any LogOnlyError) {
        let failure = CommunityFailure(error)

        #expect(failure.localizedDescription == "Something went wrong.")
        #expect(failure.recoverySuggestion == "Try again in a moment.")
    }

    /// What a newer OS may answer with, and this build has never heard of.
    @Test("a code this build does not know is not mistaken for one it does")
    func unrecognizedCodeIsNotGuessedAt() {
        let error = CKError(_nsError: NSError(domain: CKErrorDomain, code: 999_999))

        guard case .unavailable = CloudKitCommunityTransport.failure(from: error, while: "browsing")
        else {
            Issue.record("An unknown CloudKit code should keep its diagnostic.")
            return
        }
    }

    /// A search that is superseded is cancelled: a `CancellationError` before
    /// CloudKit was asked, and `CKError(.operationCancelled)` once it was.
    /// Every caller checks for the first alone.
    @Test(
        "a cancellation is thrown as a cancellation, never mapped",
        arguments: [CancellationError() as any Error, CKError(.operationCancelled)]
    )
    func cancellationsStayCancellations(error: any Error) {
        #expect(CloudKitCommunityTransport.thrown(from: error, while: "browsing") is CancellationError)
    }

    @Test("a failure is thrown as the mapping reads it")
    func failuresAreThrownMapped() {
        let thrown = CloudKitCommunityTransport.thrown(from: CKError(.networkFailure), while: "browsing")

        #expect(thrown as? CommunityFailure == .unreachable)
    }
}
