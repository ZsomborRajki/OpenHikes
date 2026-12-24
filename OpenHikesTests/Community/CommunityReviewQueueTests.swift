//
//  CommunityReviewQueueTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import Testing

/// When the reviewer's queue asks, and what it does with the answer. Every
/// hiker's app asks and the server is what answers differently, so an ordinary
/// launch spends one request on it, and a refusal and a failure both draw
/// nothing.
@MainActor
@Suite("Community review queue")
struct CommunityReviewQueueTests {
    /// A published set of photographs a reviewer may take down.
    private static let photos = CommunityPhotoAttribution(
        contributionID: "contribution-1",
        photoSubmissionID: "submission-1",
        credit: "Aino",
        authorID: "author-1"
    )

    /// Not private: `CommunityReviewQueueTests+Retry.swift` waits the same way.
    func settle(
        _ queue: CommunityReviewQueue,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await settleDelegateHop(until: "the review queue to finish loading", sourceLocation: sourceLocation) {
            !queue.isLoading
        }
    }

    @Test("selecting the tab asks once and keeps what came back")
    func selectingTheTabAsksOnce() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub(), .stub(id: "notice-2")]))
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)

        #expect(queue.pending.count == 2)
        #expect(transport.recording.queueRequests == 1)
    }

    @Test("leaving the tab and coming back does not ask again")
    func returningToTheTabDoesNotAskAgain() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub()]))
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)
        queue.stopBrowsing()
        queue.startBrowsing()
        await settle(queue)

        #expect(transport.recording.queueRequests == 1, "one launch, one question")
    }

    /// The launch asks once, so rows dropped on the way out would stay gone
    /// until the app was relaunched.
    @Test("leaving the tab and coming back still shows the queue")
    func leavingAndReturningKeepsTheRows() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub(), .stub(id: "notice-2")]))
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)
        #expect(queue.pending.count == 2)

        queue.stopBrowsing()
        queue.startBrowsing()
        await settle(queue)

        #expect(queue.pending.count == 2, "the rows are still there")
        #expect(queue.isReviewer)
        #expect(transport.recording.queueRequests == 1, "and cost nothing to get back")
    }

    /// A request cancelled on the way out was told nothing, so it does not
    /// count as the launch's one question.
    @Test("a request abandoned on the way out is asked again on the way back")
    func anAbandonedRequestIsAskedAgain() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub()]))
        let gate = AsyncGate()
        transport.beforeQueueReturns = { await gate.wait() }
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        queue.stopBrowsing()
        // Counted off the main actor, so it could otherwise land after the
        // second request has settled the queue.
        await settleDelegateHop(until: "the abandoned request reached the transport") {
            transport.recording.queueRequests == 1
        }
        // Opened before the second selection, so that its request is not held
        // too.
        await gate.open()
        queue.startBrowsing()
        await settle(queue)

        #expect(transport.recording.queueRequests == 2)
        #expect(queue.pending.count == 1)
    }

    /// What every hiker who is not a reviewer gets.
    @Test("a refused queue leaves nothing to draw and nobody a reviewer")
    func aRefusedQueueDrawsNothing() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .failure(.notPermitted)
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)

        #expect(queue.pending.isEmpty)
        #expect(!queue.isReviewer)
        #expect(transport.recording.queueRequests == 1)
    }

    /// ``isReviewer`` is an answer of its own because of this: a reviewer with
    /// nothing waiting may still take a published hike down.
    @Test("an empty queue that was allowed still means reviewer")
    func anAllowedEmptyQueueStillMeansReviewer() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([]))
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)

        #expect(queue.pending.isEmpty)
        #expect(queue.isReviewer, "the read succeeded, which is the whole signal")
    }

    /// A lost signal must not take the takedown action away for the rest of the
    /// launch.
    @Test("a network failure does not revoke the reviewer answer")
    func aNetworkFailureDoesNotRevokeReviewer() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub()]))
        let queue = CommunityReviewQueue(transport: transport)
        queue.startBrowsing()
        await settle(queue)
        #expect(queue.isReviewer)

        transport.pendingResult = .failure(.unreachable)
        queue.refresh()
        await settle(queue)

        #expect(queue.isReviewer, "unreachable is not a refusal")
    }

    /// Deliberate, and not an oversight: most of the hikers whose app asks have
    /// never heard of a review queue.
    @Test("a failed load says nothing and leaves the list empty")
    func aFailedLoadSaysNothing() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .failure(.unreachable)
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)

        #expect(queue.pending.isEmpty)
        #expect(!queue.isLoading)
    }

    @Test("refreshing asks again")
    func refreshingAsksAgain() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub()]))
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)
        queue.refresh()
        await settle(queue)

        #expect(transport.recording.queueRequests == 2)
    }

    @Test("no transport asks nothing")
    func noTransportAsksNothing() async {
        let queue = CommunityReviewQueue(transport: nil)

        queue.startBrowsing()
        await settle(queue)

        #expect(queue.pending.isEmpty)
        #expect(queue.issuedRequests == 0)
    }

    @Test("a decided submission is forgotten without asking again")
    func decidedSubmissionsAreForgotten() async {
        let transport = StubCommunityTransport()
        let decided = CommunityPendingSubmission.stub(id: "notice-1")
        let other = CommunityPendingSubmission.stub(id: "notice-2")
        transport.pendingResult = .success(.hikes([decided, other]))
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)
        queue.forget(decided)

        #expect(queue.pending.map(\.id) == ["notice-2"])
        #expect(transport.recording.queueRequests == 1, "no round trip to drop a row")
    }

    /// A decision changes the answer, and without this a reviewer would not see
    /// what arrived while they worked until the next launch.
    @Test("acting spends the launch's question, so the next selection asks again")
    func actingMakesTheNextSelectionAskAgain() async {
        let transport = StubCommunityTransport()
        let decided = CommunityPendingSubmission.stub(id: "notice-1")
        transport.pendingResult = .success(.hikes([decided, .stub(id: "notice-2")]))
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)
        queue.forget(decided)
        #expect(transport.recording.queueRequests == 1, "not on the way back to the list")

        queue.stopBrowsing()
        queue.startBrowsing()
        await settle(queue)

        #expect(transport.recording.queueRequests == 2)
        #expect(queue.pending.map(\.id) == ["notice-1", "notice-2"], "the server's answer, not ours")
    }

    /// The contribution was published, so it has no notice to drop and the
    /// launch's answer stands. The trail behind the gallery stops drawing it by
    /// this id (`CommunityContributionVisibilityTests`).
    @Test("a takedown is remembered for the screen behind it and costs no request")
    func aTakeDownIsRememberedWithoutRefetching() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub()]))
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)
        #expect(queue.takenDownContributions.isEmpty)

        queue.tookDown(contribution: "contribution-1")

        #expect(queue.takenDownContributions == ["contribution-1"])
        #expect(queue.pending.count == 1, "a published contribution was never in the queue")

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
        transport.takeDownPhotosResult = .success(.unlisted(cleanupFailure: .unreachable))
        let queue = CommunityReviewQueue(transport: nil)

        let outcome = try await queue.takeDown(Self.photos, through: transport)

        #expect(outcome == .unlisted(cleanupFailure: .unreachable))
        #expect(queue.takenDownContributions == [Self.photos.contributionID])
    }

    /// An id recorded here would take photographs that are still published off
    /// the trail's strip.
    @Test("a takedown that removed nothing hides nothing")
    func aFailedTakeDownHidesNothing() async {
        let transport = StubCommunityTransport()
        transport.takeDownPhotosResult = .failure(.unreachable)
        let queue = CommunityReviewQueue(transport: nil)

        await #expect(throws: CommunityFailure.unreachable) {
            try await queue.takeDown(Self.photos, through: transport)
        }

        #expect(queue.takenDownContributions.isEmpty)
    }

    @Test("taking the same photographs down again after a partial outcome finishes the job")
    func retryingAfterAPartialTakeDown() async throws {
        let transport = StubCommunityTransport()
        let queue = CommunityReviewQueue(transport: nil)

        transport.takeDownPhotosResult = .success(.unlisted(cleanupFailure: .unreachable))
        _ = try await queue.takeDown(Self.photos, through: transport)
        transport.takeDownPhotosResult = .success(.complete)
        let retried = try await queue.takeDown(Self.photos, through: transport)

        #expect(retried == .complete)
        #expect(queue.takenDownContributions == [Self.photos.contributionID])
        #expect(transport.recording.takenDownPhotos == [Self.photos, Self.photos])
    }

    /// A connection that is still gone fails the second try at the published
    /// record, which is deleted already. Thrown, it would say that nothing had
    /// been taken down.
    @Test("a second try that gets no further still says the photographs are off the hike")
    func aRetryThatFailsIsStillAPartialTakeDown() async throws {
        let transport = StubCommunityTransport()
        let queue = CommunityReviewQueue(transport: nil)

        transport.takeDownPhotosResult = .success(.unlisted(cleanupFailure: .notPermitted))
        _ = try await queue.takeDown(Self.photos, through: transport)
        transport.takeDownPhotosResult = .failure(.unreachable)
        let retried = try await queue.takeDown(Self.photos, through: transport)

        #expect(retried == .unlisted(cleanupFailure: .unreachable))
        #expect(queue.takenDownContributions == [Self.photos.contributionID])
    }

    /// A cancelled task still runs to its end, and without the generation it
    /// would clear ``isLoading`` for the request that replaced it.
    @Test("a superseded request does not clear the flag for the one that replaced it")
    func aSupersededRequestLeavesTheFlagAlone() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub()]))
        let queue = CommunityReviewQueue(transport: transport)
        let gate = AsyncGate()
        transport.beforeQueueReturns = { await gate.wait() }

        queue.startBrowsing()
        // Not waited for, so that the second is in flight when this one comes
        // back.
        queue.stopBrowsing()
        queue.refresh()
        // Both held at the transport before either may answer. They are counted
        // off the main actor, so the second could otherwise settle the queue
        // before the first had been asked.
        await settleDelegateHop(until: "both requests reached the transport") {
            transport.recording.queueRequests == 2
        }
        await gate.open()
        await settle(queue)

        #expect(transport.recording.queueRequests == 2)
        #expect(queue.pending.count == 1, "the second answer stands")
        #expect(!queue.isLoading)
    }
}
