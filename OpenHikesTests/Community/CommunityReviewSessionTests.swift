//
//  CommunityReviewSessionTests.swift
//  OpenHikesTests
//
//  A review in progress through a turn of the phone (#1353).
//
//  The two review screens kept their decisions as their own `@State`, so the
//  screen a turn built in the other host started the review over: it
//  downloaded the submission again, put back the photographs struck off and
//  the title as sent, and forgot a decision already under way. These hold the
//  review to its route instead — kept by ``SheetPresentation`` while the
//  route is on the stack, ended when it leaves — and the screens that come up
//  for it to one download between them.
//
//  And a decision that lands after the reviewer has gone Back: the queue
//  forgets the row, and whatever they have opened since stays.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Community review session", .timeLimit(.minutes(1)))
struct CommunityReviewSessionTests {
    private static let correctedTitle = "Karwendelhaus, by the north side"

    @Test("a hike's review outlives a turn of the phone, and its downloads go with its route")
    func aHikesReviewFollowsItsRoute() async throws {
        let pending = CommunityPendingSubmission.stub()
        let route = SheetRoute.pendingSubmission(pending)
        let queue = CommunityReviewQueue(transport: nil)
        let presentation = SheetPresentation()
        presentation.path = [route]
        let review = presentation.review(of: pending, in: queue)
        #expect(review.titleDraft == pending.title, "the title starts as the one that was sent")
        review.titleDraft = Self.correctedTitle
        review.decisions.toggleRemoval(of: 1) { _ in /* nothing has arrived to show */ }
        let staging = try Self.download(into: review.decisions)

        for layout in [SheetLayout.sidePanel, .bottomSheet] {
            presentation.layout = layout
            #expect(presentation.review(of: pending, in: queue) === review)
            #expect(review.titleDraft == Self.correctedTitle, "the correction stays")
            #expect(review.decisions.removedPhotos == [1], "and so does the photograph struck off")
            #expect(!review.decisions.hasEnded && FileManager.default.fileExists(atPath: staging.path))
        }

        presentation.path = []
        #expect(review.decisions.hasEnded)
        await settleDelegateHop(until: "the downloads to go once nothing is using them") {
            !FileManager.default.fileExists(atPath: staging.path)
        }

        presentation.path = [route]
        let next = presentation.review(of: pending, in: queue)
        #expect(next !== review, "opening it again is a new review")
        #expect(next.titleDraft == pending.title && next.decisions.removedPhotos.isEmpty)
    }

    @Test("a contribution's review outlives a turn of the phone, and its downloads go with its route")
    func aContributionsReviewFollowsItsRoute() async throws {
        let pending = CommunityPendingPhotos.stub()
        let route = SheetRoute.pendingPhotos(pending)
        let queue = CommunityReviewQueue(transport: nil)
        let presentation = SheetPresentation()
        presentation.path = [route]
        let decisions = presentation.review(of: pending, in: queue)
        decisions.toggleRemoval(of: 0) { _ in /* nothing has arrived to show */ }
        let staging = try Self.download(into: decisions)

        for layout in [SheetLayout.sidePanel, .bottomSheet] {
            presentation.layout = layout
            #expect(presentation.review(of: pending, in: queue) === decisions)
            #expect(decisions.removedPhotos == [0])
            #expect(!decisions.hasEnded)
        }

        // Taken off the stack by the decision landing, which empties the path.
        presentation.path = []
        #expect(decisions.hasEnded)
        await settleDelegateHop(until: "the downloads to go once nothing is using them") {
            !FileManager.default.fileExists(atPath: staging.path)
        }
        presentation.path = [route]
        #expect(presentation.review(of: pending, in: queue) !== decisions)
    }

    /// A turn takes one screen away and brings another up for the same
    /// review, and the turn back to portrait can do that twice. Only the
    /// first one's question is a request; the others find it out, or its
    /// answer in, and put that answer back on the map.
    @Test("the screens that come up for a review ask for it once, and each shows the map what has arrived")
    func screensComingUpForAReviewAskOnce() async {
        let decisions = CommunityReviewDecisions<CommunityPhotoContribution>(
            submissionID: "submission-1",
            listing: .stub(),
            queue: CommunityReviewQueue(transport: nil)
        )
        let gate = TestGate()
        let requests = RequestCount()
        let arriving = Self.contribution
        let download: @Sendable (URL) async -> CommunityPhotoContribution = { _ in
            await requests.add()
            await gate.wait()
            return arriving
        }
        var shown = 0

        decisions.begin(loading: download) { _ in shown += 1 }
        decisions.begin(loading: download) { _ in shown += 1 }
        await settleDelegateHop(until: "the first download to be out") { gate.isHolding }
        gate.open()
        await settleDelegateHop(until: "the contribution to arrive") { decisions.hasLoaded }
        #expect(await requests.count == 1, "the second screen waits for the first one's download")
        #expect(shown == 1)

        decisions.begin(loading: download) { _ in shown += 1 }
        #expect(shown == 2, "a screen coming up once it is in shows it on the map")
        #expect(await requests.count == 1)

        decisions.end()
        decisions.begin(loading: download) { _ in shown += 1 }
        #expect(await requests.count == 1, "nothing starts once the route has gone")
    }

    @Test("a download that failed stays failed for the next screen, until it is asked for again")
    func aFailedDownloadWaitsForTryAgain() async {
        let decisions = CommunityReviewDecisions<CommunityPhotoContribution>(
            submissionID: "submission-1",
            listing: .stub(),
            queue: CommunityReviewQueue(transport: nil)
        )
        let arriving = Self.contribution
        var shown = 0
        let hasFailed = {
            if case .failed = decisions.phase { true } else { false }
        }

        decisions.begin(loading: { _ in throw CommunityFailure.unreachable }, thenShowing: { _ in shown += 1 })
        await settleDelegateHop(until: "the download to fail") { hasFailed() }
        decisions.begin(loading: { _ in arriving }, thenShowing: { _ in shown += 1 })
        #expect(hasFailed(), "a turn of the phone does not ask again")

        decisions.retry(loading: { _ in arriving }, thenShowing: { _ in shown += 1 })
        await settleDelegateHop(until: "the contribution to arrive") { decisions.hasLoaded }
        #expect(shown == 1)

        decisions.end()
        decisions.retry(loading: { _ in arriving }, thenShowing: { _ in shown += 1 })
        #expect(decisions.hasLoaded, "nothing starts once the route has gone")
    }

    @Test("a hike's decision that lands after Back forgets its row and leaves the next review alone")
    func aHikesDecisionLandingAfterBackLeavesTheNextReview() async throws {
        let decided = CommunityPendingSubmission.stub()
        let other = CommunityPendingSubmission.stub(id: "notice-2", submissionID: "submission-2")
        let queue = try await Self.queue(holding: CommunityReviewBatch(hikes: [decided, other], photographs: []))
        let presentation = SheetPresentation()
        presentation.path = [.pendingSubmission(decided)]
        let gate = TestGate()
        Self.decide(
            on: presentation.review(of: decided, in: queue).decisions,
            of: .pendingSubmission(decided),
            in: presentation,
            waitingOn: gate
        ) { queue.forget(decided) }

        presentation.path = []
        presentation.path = [.pendingSubmission(other)]
        let next = presentation.review(of: other, in: queue)
        next.titleDraft = Self.correctedTitle
        next.decisions.toggleRemoval(of: 1) { _ in /* nothing has arrived to show */ }
        await settleDelegateHop(until: "the decision to be out") { gate.isHolding }
        gate.open()
        await settleDelegateHop(until: "the queue to forget the row") { queue.waiting.hikes == [other] }

        #expect(presentation.path == [.pendingSubmission(other)], "the review opened since stays up")
        #expect(presentation.review(of: other, in: queue) === next && !next.decisions.hasEnded)
        #expect(next.titleDraft == Self.correctedTitle && next.decisions.removedPhotos == [1])
    }

    @Test("a contribution's decision that lands after Back forgets its row and leaves the next screen alone")
    func aContributionsDecisionLandingAfterBackLeavesTheNextScreen() async throws {
        let decided = CommunityPendingPhotos.stub()
        let queue = try await Self.queue(holding: CommunityReviewBatch(hikes: [], photographs: [decided]))
        let presentation = SheetPresentation()
        presentation.path = [.pendingPhotos(decided)]
        let gate = TestGate()
        Self.decide(
            on: presentation.review(of: decided, in: queue),
            of: .pendingPhotos(decided),
            in: presentation,
            waitingOn: gate
        ) { queue.forget(decided) }

        presentation.path = []
        presentation.path = [.totals]
        await settleDelegateHop(until: "the decision to be out") { gate.isHolding }
        gate.open()
        await settleDelegateHop(until: "the queue to forget the row") { queue.waiting.photographs.isEmpty }

        #expect(presentation.path == [.totals])
    }

    /// Opened again, which its row does not allow meanwhile, the review is a
    /// new one, about a row the first one has just settled.
    @Test("a decision leaves its own review's screen, opened again or never left", arguments: [false, true])
    func aDecisionLeavesItsOwnReview(openedAgain: Bool) async throws {
        let pending = CommunityPendingSubmission.stub()
        let queue = try await Self.queue(holding: CommunityReviewBatch(hikes: [pending], photographs: []))
        let route = SheetRoute.pendingSubmission(pending)
        let presentation = SheetPresentation()
        presentation.path = [route]
        let review = presentation.review(of: pending, in: queue)
        let gate = TestGate()
        Self.decide(on: review.decisions, of: route, in: presentation, waitingOn: gate) { queue.forget(pending) }

        if openedAgain {
            presentation.path = []
            presentation.path = [route]
            #expect(presentation.review(of: pending, in: queue) !== review)
        }
        await settleDelegateHop(until: "the decision to be out") { gate.isHolding }
        gate.open()
        await settleDelegateHop(until: "the queue to forget the row") { queue.waiting.hikes.isEmpty }

        #expect(presentation.path.isEmpty)
    }

    /// A decision that waits on `gate`, wired to the sheet as
    /// `MapSheet+Review.swift` wires a review screen's.
    private static func decide<Subject>(
        on decisions: CommunityReviewDecisions<Subject>,
        of route: SheetRoute,
        in presentation: SheetPresentation,
        waitingOn gate: TestGate,
        thenForgetting forget: @escaping () -> Void
    ) {
        decisions.decide(
            leaving: { presentation.path.removeAll() },
            ifStill: { presentation.path.contains(route) },
            { await gate.wait() },
            thenForgetting: forget
        )
    }

    /// A reviewer's queue with `batch` in it.
    private static func queue(holding batch: CommunityReviewBatch) async throws -> CommunityReviewQueue {
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(batch)
        let queue = CommunityReviewQueue(transport: transport)
        queue.startBrowsing()
        await settleDelegateHop(until: "the queue to arrive") { queue.waiting == batch }
        try #require(!queue.waiting.isEmpty)
        return queue
    }

    private static let contribution = CommunityPhotoContribution(
        id: "contribution-1",
        photoSubmissionID: "submission-1",
        authorName: "Aino",
        authorID: "author-1",
        publishedAt: Date(timeIntervalSince1970: 0),
        photoPins: [],
        photoFileURLs: []
    )

    /// Writes a photograph into the review's staging directory, as its
    /// download would have.
    private static func download<Subject>(into decisions: CommunityReviewDecisions<Subject>) throws -> URL {
        try FileManager.default.createDirectory(at: decisions.staging, withIntermediateDirectories: true)
        try Data("photo".utf8).write(to: decisions.staging.appending(path: "photo-0.jpeg"))
        return decisions.staging
    }
}

/// How many times the download was asked for, from whichever task asked.
private actor RequestCount {
    private(set) var count = 0

    func add() {
        count += 1
    }
}
