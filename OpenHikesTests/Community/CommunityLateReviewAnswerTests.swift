//
//  CommunityLateReviewAnswerTests.swift
//  OpenHikesTests
//
//  A reviewer's decision or takedown whose answer comes after they have gone
//  back. A failure waits on the queue, where the *Community* list says it, and
//  a success leaves only the screen it is about.
//

import Foundation
@testable import OpenHikes
import SwiftUI
import Testing

@MainActor
@Suite("Community review answers after Back", .timeLimit(.minutes(1)))
struct CommunityLateReviewAnswerTests {
    private static let photographs = CommunityPhotoAttribution(
        contributionID: "contribution-1",
        photoSubmissionID: "photo-submission-1",
        credit: "Aino",
        authorID: "author-1"
    )
    nonisolated private static let photograph = PhotoGallerySource.file(URL(filePath: "/tmp/visit-1/photo-0.jpeg"))
    nonisolated private static let nextPhotograph = PhotoGallerySource.file(URL(filePath: "/tmp/visit-1/photo-1.jpeg"))
    nonisolated private static let otherHikesPhotograph = PhotoGallerySource
        .file(URL(filePath: "/tmp/visit-2/photo-0.jpeg"))

    private let transport = StubCommunityTransport()
    private let queue: CommunityReviewQueue
    private let presentation = SheetPresentation()
    private let gallery = PhotoGallery()
    private let gate = TestGate()

    init() {
        queue = CommunityReviewQueue(transport: transport)
        transport.beforeTakeDownReturns = { [gate] in await gate.wait() }
    }

    /// Takes `listing` down from its own screen, as its menu does.
    private func takeDown(_ listing: CommunityListing) {
        presentation.path = [.communityHike(listing)]
        CommunityHikeView(
            session: presentation.communityPreview(of: listing),
            transport: transport,
            blockList: .scratch(),
            browser: CommunityBrowser(transport: nil, blockList: .scratch()),
            review: queue,
            onImport: { _ in /* nothing is added here */ },
            onBlock: { [presentation] in presentation.leave(.communityHike(listing)) },
            remainsPushed: { [presentation] in presentation.isPresentingCommunityHike(listing) }
        )
        .takeDown()
    }

    /// Takes ``photographs`` down from the gallery open on one of them.
    private func takeThePhotographsDown() {
        gallery.open(at: Self.photograph) { EmptyView() }
        CommunityPhotoActions(
            contribution: Self.photographs,
            listing: .stub(),
            blockList: .scratch(),
            review: queue,
            isTakingDown: .constant(false),
            gallery: gallery,
            photographs: [Self.photograph, Self.nextPhotograph]
        )
        .takeDown()
    }

    /// Has the request on its way before the reviewer goes anywhere.
    private func requestGoesOut() async {
        await settleDelegateHop(until: "the request to go out") { gate.isHolding }
    }

    /// Lets the answer come. The screen that asked hears it in the same step
    /// of the main actor that lets the submission go.
    private func answer(about submissionID: String) async {
        gate.open()
        await settleDelegateHop(until: "its answer") { !queue.isDeciding(submissionID) }
    }

    // MARK: - A failure

    @Test("a decision that fails is kept on the queue", arguments: [CommunityUploadKind.route, .photos])
    func aDecisionIsKept(about kind: CommunityUploadKind) async {
        let hike = CommunityPendingSubmission.stub()
        let photos = CommunityPendingPhotos.stub()
        switch kind {
        case .route:
            presentation.path = [.pendingSubmission(hike)]
            fail(presentation.review(of: hike, in: queue).decisions)
        case .photos:
            presentation.path = [.pendingPhotos(photos)]
            fail(presentation.review(of: photos, in: queue))
        }
        await requestGoesOut()

        presentation.path = []
        let submissionID = kind == .route ? hike.submissionID : photos.photoSubmissionID
        await answer(about: submissionID)

        #expect(queue.outcomes == [
            CommunityReviewOutcome(
                kind: kind,
                submissionID: submissionID,
                name: kind == .route ? hike.title : photos.authorName,
                ending: .undecided,
                failure: .unreachable
            ),
        ])
    }

    private func fail<Subject>(_ decisions: CommunityReviewDecisions<Subject>) {
        decisions.decide(
            leaving: { /* gone */ },
            ifStill: { false },
            { [gate] in
                await gate.wait()
                try Task.checkCancellation()
                throw CommunityFailure.unreachable
            },
            thenForgetting: { /* no row behind this */ }
        )
    }

    @Test("a hike's takedown that fails is kept on the queue", arguments: [false, true])
    func aHikesTakedownIsKept(halfWay: Bool) async {
        transport.takeDownResult = halfWay
            ? .success(.unlisted(cleanupFailure: .unreachable))
            : .failure(.unreachable)
        let listing = CommunityListing.stub()
        takeDown(listing)
        await requestGoesOut()

        presentation.path = []
        await answer(about: "submission-1")

        #expect(queue.outcomes == [
            CommunityReviewOutcome(
                kind: .route,
                submissionID: "submission-1",
                name: listing.title,
                ending: halfWay ? .unfinished : .notTakenDown,
                failure: .unreachable
            ),
        ])
    }

    @Test("photographs’ takedown that fails is kept on the queue", arguments: [false, true])
    func aPhotographsTakedownIsKept(halfWay: Bool) async {
        transport.takeDownResult = halfWay
            ? .success(.unlisted(cleanupFailure: .unreachable))
            : .failure(.unreachable)
        takeThePhotographsDown()
        await requestGoesOut()

        gallery.close()
        await answer(about: Self.photographs.photoSubmissionID)

        #expect(queue.outcomes == [
            CommunityReviewOutcome(
                kind: .photos,
                submissionID: Self.photographs.photoSubmissionID,
                name: "Aino",
                ending: halfWay ? .unfinished : .notTakenDown,
                failure: .unreachable
            ),
        ])
    }

    // MARK: - A success

    /// Where a reviewer has gone while a takedown is out.
    nonisolated enum Whereabouts: CaseIterable {
        case stillThere, underAnotherScreen, elsewhere
    }

    @Test("a hike taken down leaves its own screen, and no other", arguments: Whereabouts.allCases)
    func aHikeTakenDownLeavesItsOwnScreen(from whereabouts: Whereabouts) async {
        let next = SheetRoute.communityHike(.stub(id: "listing-2", submissionID: "submission-2"))
        takeDown(.stub())
        await requestGoesOut()

        switch whereabouts {
        case .stillThere: break
        case .underAnotherScreen: presentation.path.append(.totals)
        case .elsewhere: presentation.path = [next]
        }
        await answer(about: "submission-1")

        let expected: [SheetRoute] = switch whereabouts {
        case .stillThere: []
        case .underAnotherScreen: [.totals]
        case .elsewhere: [next]
        }
        #expect(presentation.path == expected)
        #expect(queue.outcomes.isEmpty)
    }

    @Test("photographs taken down close a gallery on one of them, and no other", arguments: [
        photograph, nextPhotograph, otherHikesPhotograph,
    ])
    func photographsTakenDownCloseTheirOwnGallery(openOn page: PhotoGallerySource) async {
        takeThePhotographsDown()
        await requestGoesOut()

        if page != Self.photograph {
            gallery.close()
            gallery.open(at: page) { EmptyView() }
        }
        await answer(about: Self.photographs.photoSubmissionID)

        #expect(gallery.page == (page == Self.otherHikesPhotograph ? page : nil))
        #expect(queue.outcomes.isEmpty)
    }
}
