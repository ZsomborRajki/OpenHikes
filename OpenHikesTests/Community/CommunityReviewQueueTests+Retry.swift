//
//  CommunityReviewQueueTests+Retry.swift
//  OpenHikesTests
//
//  When the launch's one question is asked again, and what a later answer says
//  of the role. What counts as an answer is in ``CommunityReviewQueue``.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

extension CommunityReviewQueueTests {
    @Test("a read that answered nothing is asked again on a later selection")
    func anUnansweredReadIsAskedAgain() async {
        let clock = TestClock()
        let transport = StubCommunityTransport()
        transport.pendingResult = .failure(.unreachable)
        let queue = CommunityReviewQueue(transport: transport, now: clock.read)
        queue.startBrowsing()
        await settle(queue)
        #expect(queue.waiting.isEmpty, "and nothing was said about it")

        queue.stopBrowsing()
        transport.pendingResult = .success(.hikes([.stub(), .stub(id: "notice-2")]))
        clock.advance(by: CommunityReviewQueue.retryDelay)
        queue.startBrowsing()
        await settle(queue)

        #expect(transport.recording.queueRequests == 2)
        #expect(queue.waiting.hikes.count == 2)
        #expect(queue.isReviewer)

        queue.stopBrowsing()
        queue.startBrowsing()
        await settle(queue)
        #expect(transport.recording.queueRequests == 2, "and now the launch has its answer")
    }

    @Test("a selection inside the wait after a failure does not ask")
    func aSelectionInsideTheWaitDoesNotAsk() async {
        let clock = TestClock()
        let transport = StubCommunityTransport()
        transport.pendingResult = .failure(.unreachable)
        let queue = CommunityReviewQueue(transport: transport, now: clock.read)
        queue.startBrowsing()
        await settle(queue)

        clock.advance(by: CommunityReviewQueue.retryDelay - 1)
        queue.stopBrowsing()
        queue.startBrowsing()
        await settle(queue)
        #expect(transport.recording.queueRequests == 1)

        clock.advance(by: 1)
        queue.stopBrowsing()
        queue.startBrowsing()
        await settle(queue)
        #expect(transport.recording.queueRequests == 2)
    }

    @Test("a refusal is the launch's answer, however long it has been")
    func aRefusalIsAskedOnce() async {
        let clock = TestClock()
        let transport = StubCommunityTransport()
        transport.pendingResult = .failure(.notPermitted)
        let queue = CommunityReviewQueue(transport: transport, now: clock.read)
        queue.startBrowsing()
        await settle(queue)

        clock.advance(by: CommunityReviewQueue.retryDelay * 10)
        queue.stopBrowsing()
        queue.startBrowsing()
        await settle(queue)

        #expect(transport.recording.queueRequests == 1)
        #expect(!queue.isReviewer)
    }

    /// Asked again, it would be told the same until the hiker signs in.
    @Test("a signed-out device is the launch's answer too")
    func aSignedOutDeviceIsAskedOnce() async {
        let clock = TestClock()
        let transport = StubCommunityTransport()
        transport.pendingResult = .failure(.notSignedIn)
        let queue = CommunityReviewQueue(transport: transport, now: clock.read)
        queue.startBrowsing()
        await settle(queue)

        clock.advance(by: CommunityReviewQueue.retryDelay * 10)
        queue.stopBrowsing()
        queue.startBrowsing()
        await settle(queue)

        #expect(transport.recording.queueRequests == 1)
        #expect(queue.waiting.isEmpty)
    }

    @Test("a refusal takes the reviewer answer back")
    func aRefusalRevokesReviewer() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub()]))
        let queue = CommunityReviewQueue(transport: transport)
        queue.startBrowsing()
        await settle(queue)
        #expect(queue.isReviewer)

        transport.pendingResult = .failure(.notPermitted)
        queue.refresh()
        await settle(queue)

        #expect(transport.recording.queueRequests == 2)
        #expect(!queue.isReviewer)
    }

    @Test("a signed-out answer does not revoke the reviewer answer")
    func aSignedOutAnswerDoesNotRevokeReviewer() async {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(.hikes([.stub()]))
        let queue = CommunityReviewQueue(transport: transport)
        queue.startBrowsing()
        await settle(queue)
        #expect(queue.isReviewer)

        transport.pendingResult = .failure(.notSignedIn)
        queue.refresh()
        await settle(queue)

        #expect(transport.recording.queueRequests == 2)
        #expect(queue.isReviewer)
    }

    /// Leaving the tab cancels the read, and a cancelled read usually comes
    /// back as a failure.
    @Test("a read abandoned on the way out holds no later selection back")
    func anAbandonedFailureHoldsNothingBack() async {
        let clock = TestClock()
        let transport = StubCommunityTransport()
        transport.pendingResult = .failure(.unreachable)
        let gate = TestGate()
        let returned = Mutex(false)
        transport.beforeQueueReturns = {
            await gate.wait()
            returned.withLock { $0 = true }
        }
        let queue = CommunityReviewQueue(transport: transport, now: clock.read)

        queue.startBrowsing()
        queue.stopBrowsing()
        await settleDelegateHop(until: "the abandoned read to be out") { gate.isHolding }
        gate.open()
        await settleDelegateHop(until: "the abandoned read to come back") {
            returned.withLock { $0 }
        }
        // And its failure to reach the queue, behind it on the main actor.
        await settleDelegateHop()

        transport.pendingResult = .success(.hikes([.stub()]))
        queue.startBrowsing()
        await settle(queue)

        #expect(transport.recording.queueRequests == 2)
        #expect(queue.waiting.hikes.count == 1)
    }
}
