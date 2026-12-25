//
//  CommunityReviewDecisionTests.swift
//  OpenHikesTests
//
//  One decision about a submission at a time. The reviewer can go back while a
//  publish is out, and a decline sent from a second review meanwhile could
//  delete the submission under the listing being saved.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Community review decisions", .timeLimit(.minutes(1)))
struct CommunityReviewDecisionTests {
    /// The two kinds of row in the queue.
    enum Kind: CaseIterable {
        case hike, photographs
    }

    /// How a decision can end.
    enum Ending: CaseIterable {
        case cancelled, landed, notAReviewer, signedOut, unreachable

        var failure: (any Error)? {
            switch self {
            case .cancelled: CancellationError()
            case .landed: nil
            case .notAReviewer: CommunityFailure.notPermitted
            case .signedOut: CommunityFailure.notSignedIn
            case .unreachable: CommunityFailure.unreachable
            }
        }
    }

    /// What the queue can be told while a decision is out: the row again, no
    /// row, or that this account may not read it any more.
    enum Reload: CaseIterable {
        case dropped, kept, refused
    }

    @Test("a review opened again sends nothing until the first one's publish fails", arguments: Kind.allCases)
    func oneDecisionAtATime(about kind: Kind) async throws {
        let desk = try await Desk()
        let gate = AsyncGate()
        desk.transport.beforePublishReturns = { await gate.wait() }
        desk.transport.publishResult = .failure(.unreachable)

        let first = await desk.openReview(of: kind)
        first.publish()
        await settleDelegateHop(until: "the publish to go out") { desk.published(kind) == 1 }
        #expect(desk.isDeciding(kind))

        desk.presentation.path = []
        let second = await desk.openReview(of: kind)
        #expect(!second.canDecide(), "the first decision is still on its way")
        second.publish()
        second.decline()

        await gate.open()
        await settleDelegateHop(until: "the first publish to fail") { !desk.isDeciding(kind) }
        #expect(desk.queue.waiting.count == 2, "a failure keeps the row")
        #expect(desk.published(kind) == 1)
        #expect(desk.transport.recording.declined.isEmpty, "nor does a decision that gets past the buttons")

        #expect(second.canDecide())
        second.publish()
        await settleDelegateHop(until: "the second publish to go out and fail") {
            desk.published(kind) == 2 && !desk.isDeciding(kind)
        }
    }

    @Test("a decline names the submission under review, as the kind it is", arguments: Kind.allCases)
    func declineNamesItsSubmission(about kind: Kind) async throws {
        let desk = try await Desk()
        let review = await desk.openReview(of: kind)

        review.decline()
        await settleDelegateHop(until: "the decision to end") { !desk.isDeciding(kind) }

        #expect(desk.transport.recording.declined == (
            kind == .hike ? [.route: ["submission-1"]] : [.photos: ["photo-submission-1"]]
        ))
    }

    /// An id left behind would keep its row from opening until the next launch.
    @Test("however a decision ends, its row can be opened again", arguments: Ending.allCases, [false, true])
    func everyEndingLetsTheRowGo(ending: Ending, afterBack: Bool) async throws {
        let desk = try await Desk()
        let gate = AsyncGate()
        desk.decideOnTheHike {
            await gate.wait()
            if let failure = ending.failure { throw failure }
        }
        #expect(desk.isDeciding(.hike))
        #expect(!desk.isDeciding(.photographs), "the other row stays open")

        if afterBack { desk.presentation.path = [] }
        await gate.open()
        await settleDelegateHop(until: "the decision to end") { !desk.isDeciding(.hike) }

        #expect(desk.queue.waiting.hikes.isEmpty == (ending == .landed))
        #expect(desk.presentation.path.isEmpty == (afterBack || ending == .landed))
        #expect(desk.transport.recording.queueRequests == 1, "none of these is a word about the queue")
    }

    /// Another reviewer has decided it. Nothing but the queue's own answer
    /// takes its row away, and the reviewer has gone on to the other one.
    @Test("a submission that is gone leaves the queue, and the review opened since as it is", arguments: Kind.allCases)
    func aGoneSubmissionLeavesTheQueue(kind: Kind) async throws {
        let desk = try await Desk()
        let gate = AsyncGate()
        desk.transport.beforePublishReturns = { await gate.wait() }
        desk.transport.publishResult = .failure(.noLongerAvailable)
        await desk.openReview(of: kind).publish()
        await settleDelegateHop(until: "the publish to go out") { desk.published(kind) == 1 }

        let other: Kind = kind == .hike ? .photographs : .hike
        let next = await desk.openReview(of: other)
        let path = desk.presentation.path
        desk.decidedElsewhere(kind)
        await gate.open()
        await settleDelegateHop(until: "the queue to be read again") { desk.queue.waiting.count == 1 }

        #expect(desk.queue.waiting == desk.batch(without: kind))
        #expect(desk.presentation.path == path)
        #expect(next.canDecide())
        #expect(desk.transport.recording.queueRequests == 2)
    }

    /// A submission that is there and has no route worth drawing fails with
    /// the same words, and its row has to stay for a decline.
    @Test("a review that cannot be opened loses its row only if the queue has none", arguments: [false, true])
    func anUnopenableSubmission(isGone: Bool) async throws {
        let desk = try await Desk()
        if isGone { desk.decidedElsewhere(.hike) }

        let decisions = desk.openHikeThatIsNotThere()
        await settleDelegateHop(until: "the queue to be read again") {
            desk.transport.recording.queueRequests == 2 && !desk.queue.isLoading
        }

        #expect(desk.queue.waiting.hikes.isEmpty == isGone)
        #expect(!decisions.hasLoaded && !decisions.hasEnded, "the screen that says so stays")
    }

    @Test("a reload of the queue neither ends a decision nor keeps it", arguments: Reload.allCases)
    func aReloadLeavesTheDecisionAlone(answering reload: Reload) async throws {
        let desk = try await Desk()
        let gate = AsyncGate()
        desk.decideOnTheHike {
            await gate.wait()
            throw CommunityFailure.unreachable
        }

        switch reload {
        case .dropped: desk.transport.pendingResult = .success(CommunityReviewBatch())
        case .kept: break
        case .refused: desk.transport.pendingResult = .failure(.notPermitted)
        }
        desk.queue.refresh()
        await settleDelegateHop(until: "the queue to be read again") { !desk.queue.isLoading }
        #expect(desk.queue.waiting.hikes.isEmpty == (reload == .dropped))
        #expect(desk.queue.isReviewer == (reload != .refused))
        #expect(desk.isDeciding(.hike), "the row waits for as long as the decision does")

        await gate.open()
        await settleDelegateHop(until: "the decision to end") { !desk.isDeciding(.hike) }
    }
}

/// A reviewer's sheet over a queue with one row of each kind.
@MainActor
private final class Desk {
    let transport = StubCommunityTransport()
    let queue: CommunityReviewQueue
    let presentation = SheetPresentation()
    private let hike = CommunityPendingSubmission.stub()
    private let photographs = CommunityPendingPhotos.stub()
    private let browser = CommunityBrowser(transport: nil, blockList: .scratch())

    /// What a test does on a review's screen.
    struct Screen {
        let canDecide: () -> Bool
        let publish: () -> Void
        let decline: () -> Void
    }

    init() async throws {
        transport.pendingResult = .success(CommunityReviewBatch(hikes: [hike], photographs: [photographs]))
        queue = CommunityReviewQueue(transport: transport)
        queue.startBrowsing()
        await settleDelegateHop(until: "the queue to arrive") { [queue] in queue.waiting.count == 2 }
        try #require(!queue.waiting.isEmpty)
    }

    func isDeciding(_ kind: CommunityReviewDecisionTests.Kind) -> Bool {
        queue.isDeciding(kind == .hike ? hike.submissionID : photographs.photoSubmissionID)
    }

    /// Both rows but the one of `kind`.
    func batch(without kind: CommunityReviewDecisionTests.Kind) -> CommunityReviewBatch {
        CommunityReviewBatch(
            hikes: kind == .hike ? [] : [hike],
            photographs: kind == .hike ? [photographs] : []
        )
    }

    /// Another reviewer decides the submission of `kind`, so the queue's next
    /// answer is without it.
    func decidedElsewhere(_ kind: CommunityReviewDecisionTests.Kind) {
        transport.pendingResult = .success(batch(without: kind))
    }

    func published(_ kind: CommunityReviewDecisionTests.Kind) -> Int {
        kind == .hike ? transport.recording.published.count : transport.recording.publishedPhotos.count
    }

    /// Pushes a row's review, as a tap does, and waits for its download.
    func openReview(of kind: CommunityReviewDecisionTests.Kind) async -> Screen {
        kind == .hike ? await openHike() : await openPhotographs()
    }

    /// A decision about the hike whose answer is `work`'s.
    func decideOnTheHike(_ work: @escaping @MainActor () async throws -> Void) {
        let route = SheetRoute.pendingSubmission(hike)
        presentation.path = [route]
        presentation.review(of: hike, in: queue).decisions.decide(
            leaving: { [presentation] in presentation.path.removeAll() },
            ifStill: { [presentation] in presentation.path.contains(route) },
            work,
            thenForgetting: { [queue, hike] in queue.forget(hike) }
        )
    }

    /// Pushes the hike's review, and has its download say that it is not there.
    func openHikeThatIsNotThere() -> CommunityReviewDecisions<CommunityHikeDetail> {
        presentation.path = [.pendingSubmission(hike)]
        let decisions = presentation.review(of: hike, in: queue).decisions
        decisions.begin(
            loading: { _ in throw CommunityFailure.noLongerAvailable },
            thenShowing: { _ in /* nothing arrives */ }
        )
        return decisions
    }

    private func openHike() async -> Screen {
        let route = SheetRoute.pendingSubmission(hike)
        presentation.path = [route]
        let review = presentation.review(of: hike, in: queue)
        let screen = CommunityReviewView(
            pending: hike,
            transport: transport,
            browser: browser,
            review: review,
            onFinished: { [presentation] in presentation.path.removeAll() },
            remainsPushed: { [presentation] in presentation.path.contains(route) }
        )
        let detail = CommunityHikeDetail(
            listing: hike.prospectiveListing,
            route: [],
            photoPins: [],
            photoFileURLs: [],
            photosOnRecord: 0
        )
        await load(detail, into: review.decisions)
        return Screen(canDecide: { review.decisions.canDecide }, publish: screen.publish, decline: screen.decline)
    }

    private func openPhotographs() async -> Screen {
        let route = SheetRoute.pendingPhotos(photographs)
        presentation.path = [route]
        let decisions = presentation.review(of: photographs, in: queue)
        let screen = CommunityPhotoReviewView(
            pending: photographs,
            transport: transport,
            browser: browser,
            decisions: decisions,
            onFinished: { [presentation] in presentation.path.removeAll() },
            remainsPushed: { [presentation] in presentation.path.contains(route) }
        )
        let contribution = CommunityPhotoContribution(
            id: photographs.id,
            photoSubmissionID: photographs.photoSubmissionID,
            authorName: photographs.authorName,
            authorID: photographs.authorID,
            publishedAt: photographs.noticedAt,
            photoPins: [CommunityPhotoPin(capturedAt: photographs.takenOn, coordinate: nil)],
            photoFileURLs: [URL(fileURLWithPath: "/tmp/community-review/photo-0.jpeg")],
            photosOnRecord: 1
        )
        await load(contribution, into: decisions)
        return Screen(canDecide: { decisions.canDecide }, publish: screen.publish, decline: screen.decline)
    }

    private func load<Subject>(_ subject: Subject, into decisions: CommunityReviewDecisions<Subject>) async {
        decisions.begin(loading: { _ in subject }, thenShowing: { _ in /* no map behind this */ })
        await settleDelegateHop(until: "the submission to arrive") { decisions.hasLoaded }
    }
}
