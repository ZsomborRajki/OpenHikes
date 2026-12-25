//
//  CommunityReviewQueueTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

/// When the reviewer's queue asks, and what it does with the answer. Every
/// hiker's app asks and the server is what answers differently, so an ordinary
/// launch spends one request on it, and a refusal and a failure both draw
/// nothing.
@MainActor
@Suite("Community review queue")
struct CommunityReviewQueueTests {
    /// Not private: the suite's other files wait the same way.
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

        #expect(queue.waiting.hikes.count == 2)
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
        #expect(queue.waiting.hikes.count == 2)

        queue.stopBrowsing()
        queue.startBrowsing()
        await settle(queue)

        #expect(queue.waiting.hikes.count == 2, "the rows are still there")
        #expect(queue.isReviewer)
        #expect(transport.recording.queueRequests == 1, "and cost nothing to get back")
    }

    /// A request cancelled on the way out was told nothing, so it does not
    /// count as the launch's one question.
    @Test("a request abandoned on the way out is asked again on the way back")
    func anAbandonedRequestIsAskedAgain() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub()]))
        let gate = TestGate()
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
        gate.open()
        queue.startBrowsing()
        await settle(queue)

        #expect(transport.recording.queueRequests == 2)
        #expect(queue.waiting.hikes.count == 1)
    }

    /// What every hiker who is not a reviewer gets.
    @Test("a refused queue leaves nothing to draw and nobody a reviewer")
    func aRefusedQueueDrawsNothing() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .failure(.notPermitted)
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)

        #expect(queue.waiting.isEmpty)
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

        #expect(queue.waiting.isEmpty)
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

        #expect(queue.waiting.isEmpty)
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

        #expect(queue.waiting.isEmpty)
        #expect(queue.issuedRequests == 0)
    }

    @Test("a decided submission is forgotten without asking again")
    func decidedSubmissionsAreForgotten() async {
        let transport = StubCommunityTransport()
        let decided = CommunityPendingSubmission.stub(id: "notice-1")
        let other = CommunityPendingSubmission.stub(id: "notice-2", submissionID: "submission-2")
        transport.pendingResult = .success(.hikes([decided, other]))
        let queue = CommunityReviewQueue(transport: transport)

        queue.startBrowsing()
        await settle(queue)
        queue.forget(decided)

        #expect(queue.waiting.hikes.map(\.id) == ["notice-2"])
        #expect(transport.recording.queueRequests == 1, "no round trip to drop a row")
    }

    /// The read went out before the decision landed, so its answer can still
    /// hold the row that was decided.
    @Test("a read that was out while a decision landed does not bring its row back")
    func aReadAcrossADecisionLeavesItsRowOut() async {
        let transport = StubCommunityTransport()
        let hike = CommunityPendingSubmission.stub()
        let photographs = CommunityPendingPhotos.stub()
        let other = CommunityPendingSubmission.stub(id: "notice-2", submissionID: "submission-2")
        transport.pendingResult = .success(CommunityReviewBatch(hikes: [hike], photographs: [photographs]))
        let queue = CommunityReviewQueue(transport: transport)
        queue.startBrowsing()
        await settle(queue)

        let gate = TestGate()
        transport.beforeQueueReturns = { await gate.wait() }
        transport.pendingResult = .success(CommunityReviewBatch(hikes: [hike, other], photographs: [photographs]))
        queue.refresh()
        await settleDelegateHop(until: "the second read to go out") { transport.recording.queueRequests == 2 }
        queue.forget(hike)
        queue.forget(photographs)
        #expect(queue.waiting.isEmpty)
        gate.open()
        await settle(queue)

        #expect(queue.waiting == .hikes([other]), "and what arrived meanwhile is shown")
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
        #expect(queue.waiting.hikes.map(\.id) == ["notice-1", "notice-2"], "the server's answer, not ours")
    }

    /// A cancelled task still runs to its end.
    @Test("a superseded request does not clear the flag for the one that replaced it")
    func aSupersededRequestLeavesTheFlagAlone() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub()]))
        let queue = CommunityReviewQueue(transport: transport)
        let gate = TestGate()
        let returned = Mutex(0)
        transport.beforeQueueReturns = {
            await gate.wait()
            returned.withLock { $0 += 1 }
        }

        queue.startBrowsing()
        await settleDelegateHop(until: "the first request to be out") { gate.waiting == 1 }
        queue.stopBrowsing()
        queue.refresh()
        await settleDelegateHop(until: "the second to be out beside it") { gate.waiting == 2 }
        gate.releaseOne()
        await settleDelegateHop(until: "the first to come back") { returned.withLock { $0 } == 1 }
        // And its answer to reach the queue, behind it on the main actor.
        await settleDelegateHop()
        #expect(queue.isLoading, "the second is still out")
        #expect(queue.waiting.isEmpty)

        gate.open()
        await settle(queue)

        #expect(transport.recording.queueRequests == 2)
        #expect(queue.waiting.hikes.count == 1, "the second answer stands")
        #expect(!queue.isLoading)
    }
}
