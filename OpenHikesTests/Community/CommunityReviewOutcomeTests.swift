//
//  CommunityReviewOutcomeTests.swift
//  OpenHikesTests
//
//  What the review queue keeps of answers a reviewer has not read, and of
//  takedowns that are not finished, and what it says about them.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Community review outcomes", .timeLimit(.minutes(1)))
struct CommunityReviewOutcomeTests {
    private static let photographs = CommunityPhotoAttribution(
        contributionID: "contribution-1",
        photoSubmissionID: "photo-submission-1",
        credit: nil,
        authorID: "author-1"
    )

    private let transport = StubCommunityTransport()
    private let queue: CommunityReviewQueue

    init() {
        queue = CommunityReviewQueue(transport: transport)
    }

    private static func outcome(
        _ ending: CommunityReviewOutcome.Ending,
        kind: CommunityUploadKind = .route,
        about submissionID: String = "submission-1",
        failure: CommunityFailure = .unreachable
    ) -> CommunityReviewOutcome {
        CommunityReviewOutcome(
            kind: kind,
            submissionID: submissionID,
            name: "Pilis Ridge",
            ending: ending,
            failure: failure
        )
    }

    // MARK: - Reading

    @Test("reading one answer leaves the other to be read")
    func answersDoNotPushEachOtherOut() {
        let first = Self.outcome(.undecided)
        let second = Self.outcome(.notTakenDown, about: "submission-2")
        queue.keep(first)
        queue.keep(second)
        #expect(queue.outcomes == [first, second])

        queue.markOutcomeRead(about: second.submissionID)
        #expect(queue.outcomes == [first])
        #expect(queue.unreadOutcome(about: first.submissionID) == first)
    }

    @Test("an unfinished takedown that has been read is not said again, and stays to be finished")
    func anUnfinishedTakedownOutlivesItsReading() {
        queue.keep(Self.outcome(.unfinished(publishedID: "listing-1")))

        queue.markOutcomeRead(about: "submission-1")

        #expect(queue.unreadOutcome(about: "submission-1") == nil)
        #expect(queue.outcomes.map(\.isUnfinished) == [true])
    }

    /// Its answer can come while a second review of the submission is open.
    @Test("a failure is said once, whichever screen about its submission is open")
    func aFailureIsSaidOnce() async {
        let pending = CommunityPendingSubmission.stub()
        let presentation = SheetPresentation()
        let gate = AsyncGate()
        presentation.path = [.pendingSubmission(pending)]
        presentation.review(of: pending, in: queue).decisions.decide(
            leaving: { /* gone */ },
            ifStill: { false },
            {
                await gate.wait()
                throw CommunityFailure.unreachable
            },
            thenForgetting: { /* no row behind this */ }
        )
        presentation.path = []
        presentation.path = [.pendingSubmission(pending)]
        let second = presentation.review(of: pending, in: queue).decisions

        await gate.open()
        await settleDelegateHop(until: "the decision to fail") { !second.isDeciding }
        #expect(second.queue.unreadOutcome(about: pending.submissionID)?.ending == .undecided)

        second.queue.markOutcomeRead(about: pending.submissionID)
        #expect(queue.outcomes.isEmpty)
    }

    @Test("deciding again takes the last failure away")
    func anotherTryStartsAfresh() {
        queue.keep(Self.outcome(.undecided))
        #expect(queue.beginDecision(about: "submission-1"))
        #expect(queue.outcomes.isEmpty)
    }

    // MARK: - Finishing a takedown

    @Test("a takedown is finished from the queue, and forgotten once it is", arguments: [false, true])
    func aTakedownIsFinished(ofPhotographs: Bool) async throws {
        transport.takeDownResult = .success(.unlisted(cleanupFailure: .unavailable("submission")))
        _ = ofPhotographs ? await queue.takeDown(Self.photographs) : await queue.takeDown(CommunityListing.stub())
        let submissionID = ofPhotographs ? Self.photographs.photoSubmissionID : "submission-1"
        queue.markOutcomeRead(about: submissionID)

        // The connection fails the second try at the published record, which is
        // deleted already.
        transport.takeDownResult = .failure(.unreachable)
        await queue.finishTakedown(try #require(queue.outcomes.first))
        #expect(queue.outcomes.map(\.failure) == [.unreachable])
        #expect(queue.unreadOutcome(about: submissionID)?.isUnfinished == true, "said again, for what it is")

        let gate = AsyncGate()
        transport.beforeTakeDownReturns = { await gate.wait() }
        transport.takeDownResult = .success(.complete)
        let unfinished = try #require(queue.outcomes.first)
        let finishing = Task { await queue.finishTakedown(unfinished) }
        await settleDelegateHop(until: "the takedown to go out") { queue.isDeciding(submissionID) }
        #expect(queue.outcomes == [unfinished], "its line stays while it is on its way")
        await gate.open()
        await finishing.value

        #expect(queue.outcomes.isEmpty)
        let sent = StubCommunityTransport.Takedown(
            kind: ofPhotographs ? .photos : .route,
            publishedID: ofPhotographs ? Self.photographs.contributionID : "listing-1",
            submissionID: submissionID
        )
        #expect(transport.recording.takenDown == [sent, sent, sent])
    }

    // MARK: - What is said

    /// The advice for a published hike that is gone is about the community
    /// list, which says nothing of a submission.
    @Test("a failure is told about what it was about")
    func theWordsFollowWhatFailed() {
        let gone = CommunityFailure.noLongerAvailable
        #expect(Self.outcome(.notTakenDown, failure: gone).message == gone.recoverySuggestion)
        #expect(Self.outcome(.undecided, failure: gone).message == gone.aboutSubmission.recoverySuggestion)

        for kind in [CommunityUploadKind.route, .photos] {
            let unfinished = Self.outcome(.unfinished(publishedID: "listing-1"), kind: kind, failure: gone)
            #expect(unfinished.title == "Taken down, but not deleted")
            #expect(unfinished.message.contains(gone.aboutSubmission.recoverySuggestion ?? "?"))
            #expect(unfinished.message.hasSuffix("before you close the app."))
        }
        #expect(CommunityUploadKind.photos.reviewTitle("") == "Photos for a trail")
    }
}
