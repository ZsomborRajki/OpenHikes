//
//  CommunityReviewQueueTests+TakeDown.swift
//  OpenHikesTests
//
//  What the queue keeps of a takedown, and what it lets go out beside one.
//

import Foundation
@testable import OpenHikes
import Testing

extension CommunityReviewQueueTests {
    /// A published set of photographs a reviewer may take down.
    private static let photos = CommunityPhotoAttribution(
        contributionID: "contribution-1",
        photoSubmissionID: "photo-submission-1",
        credit: "Aino",
        authorID: "author-1"
    )

    /// What a takedown of ``photos`` is asked to delete.
    private static let photosTakedown = StubCommunityTransport.Takedown(
        kind: .photos,
        publishedID: "contribution-1",
        submissionID: "photo-submission-1"
    )

    /// The contribution was published, so it has no notice to drop and the
    /// launch's answer stands. The trail behind the gallery stops drawing it by
    /// this id (`CommunityContributionVisibilityTests`).
    @Test("a takedown is remembered for the screen behind it and costs no request")
    func aTakeDownIsRememberedWithoutRefetching() async throws {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub()]))
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)
        #expect(queue.takenDownContributions.isEmpty)

        #expect(try await queue.takeDown(Self.photos) == .complete)

        #expect(queue.takenDownContributions == ["contribution-1"])
        #expect(queue.waiting.hikes.count == 1, "a published contribution was never in the queue")

        queue.stopBrowsing()
        queue.startBrowsing()
        await settle(queue)
        #expect(transport.recording.queueRequests == 1, "nothing about the queue changed")
        #expect(queue.takenDownContributions == ["contribution-1"], "and it outlives the tab")
    }

    /// The published record is gone, so the photographs are off the hike for
    /// everybody, although the cleanup behind them was refused.
    @Test("an unlisting whose cleanup failed hides the photographs and reports the failure")
    func aPartialTakeDownHidesThePhotographs() async throws {
        let transport = StubCommunityTransport()
        transport.takeDownResult = .success(.unlisted(cleanupFailure: .unreachable))
        let queue = CommunityReviewQueue(transport: transport)

        let outcome = try await queue.takeDown(Self.photos)

        #expect(outcome == .unlisted(cleanupFailure: .unreachable))
        #expect(queue.takenDownContributions == [Self.photos.contributionID])
    }

    /// An id recorded here would take photographs that are still published off
    /// the trail's strip.
    @Test("a takedown that removed nothing hides nothing")
    func aFailedTakeDownHidesNothing() async {
        let transport = StubCommunityTransport()
        transport.takeDownResult = .failure(.unreachable)
        let queue = CommunityReviewQueue(transport: transport)

        await #expect(throws: CommunityFailure.unreachable) {
            try await queue.takeDown(Self.photos)
        }

        #expect(queue.takenDownContributions.isEmpty)
    }

    @Test("taking the same photographs down again after a partial outcome finishes the job")
    func retryingAfterAPartialTakeDown() async throws {
        let transport = StubCommunityTransport()
        let queue = CommunityReviewQueue(transport: transport)

        transport.takeDownResult = .success(.unlisted(cleanupFailure: .unreachable))
        _ = try await queue.takeDown(Self.photos)
        transport.takeDownResult = .success(.complete)
        let retried = try await queue.takeDown(Self.photos)

        #expect(retried == .complete)
        #expect(queue.takenDownContributions == [Self.photos.contributionID])
        #expect(transport.recording.takenDown == [Self.photosTakedown, Self.photosTakedown])
    }

    /// A connection that is still gone fails the second try at the published
    /// record, which is deleted already. Thrown, it would say that nothing had
    /// been taken down.
    @Test("a second try that gets no further still says the photographs are off the hike")
    func aRetryThatFailsIsStillAPartialTakeDown() async throws {
        let transport = StubCommunityTransport()
        let queue = CommunityReviewQueue(transport: transport)

        transport.takeDownResult = .success(.unlisted(cleanupFailure: .notPermitted))
        _ = try await queue.takeDown(Self.photos)
        transport.takeDownResult = .failure(.unreachable)
        for _ in 1...2 {
            #expect(try await queue.takeDown(Self.photos) == .unlisted(cleanupFailure: .unreachable))
        }
        #expect(queue.takenDownContributions == [Self.photos.contributionID])
    }

    /// The submission is still there after half a takedown, so its row can
    /// publish it again.
    @Test("a takedown that fails after another publish says that nothing was removed")
    func aHikePublishedAgainIsNotUnlisted() async throws {
        let transport = StubCommunityTransport()
        let queue = CommunityReviewQueue(transport: transport)
        let listing = CommunityListing.stub(submissionID: "submission-1")
        transport.takeDownResult = .success(.unlisted(cleanupFailure: .unreachable))
        _ = try await queue.takeDown(listing)

        #expect(queue.beginDecision(about: "submission-1"))
        queue.endDecision(about: "submission-1")

        transport.takeDownResult = .failure(.unreachable)
        await #expect(throws: CommunityFailure.unreachable) { try await queue.takeDown(listing) }
    }

    /// A publish whose answer was lost leaves its row here and its listing for
    /// everybody to open. Sent again beside a takedown, it could save a listing
    /// whose submission the takedown has deleted.
    @Test("a takedown and a decision about the same submission wait for each other", arguments: [false, true])
    func aTakeDownIsADecision(ofPhotographs: Bool) async throws {
        let transport = StubCommunityTransport()
        let queue = CommunityReviewQueue(transport: transport)
        let submissionID = ofPhotographs ? Self.photos.photoSubmissionID : "submission-1"
        let takeDown = {
            try await ofPhotographs
                ? queue.takeDown(Self.photos)
                : queue.takeDown(CommunityListing.stub(submissionID: submissionID))
        }

        #expect(queue.beginDecision(about: submissionID))
        #expect(try await takeDown() == nil, "nothing goes out beside a publish")
        #expect(transport.recording.takenDown.isEmpty)
        #expect(queue.takenDownContributions.isEmpty)
        queue.endDecision(about: submissionID)

        let gate = AsyncGate()
        transport.beforeTakeDownReturns = { await gate.wait() }
        let sent = Task { try await takeDown() }
        await settleDelegateHop(until: "the takedown to go out") { queue.isDeciding(submissionID) }
        #expect(!queue.beginDecision(about: submissionID), "nor a publish beside a takedown")
        await gate.open()

        #expect(try await sent.value == .complete)
        #expect(!queue.isDeciding(submissionID))
    }

    @Test("a whole takedown takes the row of a publish whose answer was lost, and a half one leaves it")
    func aTakeDownTakesTheRowOfItsSubmission() async throws {
        let transport = StubCommunityTransport()
        let other = CommunityPendingSubmission.stub(id: "notice-2", submissionID: "submission-2")
        transport.pendingResult = .success(.hikes([.stub(), other]))
        let queue = CommunityReviewQueue(transport: transport)
        queue.startBrowsing()
        await settle(queue)

        transport.takeDownResult = .success(.unlisted(cleanupFailure: .unreachable))
        _ = try await queue.takeDown(CommunityListing.stub())
        #expect(queue.waiting.count == 2, "its submission is still there to decline")

        transport.takeDownResult = .success(.complete)
        _ = try await queue.takeDown(CommunityListing.stub())
        #expect(queue.waiting == .hikes([other]))

        queue.stopBrowsing()
        queue.startBrowsing()
        await settle(queue)
        #expect(transport.recording.queueRequests == 2, "the reviewer dealt with a row, so the tab asks again")
    }
}
