//
//  CommunityPreviewTakedownTests.swift
//  OpenHikesTests
//
//  A reviewer's take-down, answered on the visit rather than on the screen.
//
//  A turn of the phone while CloudKit works builds the preview again in the
//  other host. While the answer was the first screen's `@State`, a take-down
//  that unlisted the hike and could not delete its submission was reported to
//  a screen nobody could see, and the list had already forgotten the row
//  (#1800). These hold the answer to ``CommunityPreviewSession``, which every
//  host of the visit draws from — ``CommunityPreviewSessionTests`` holds that
//  a turn keeps the same session.
//

@testable import OpenHikes
import Testing

@MainActor
@Suite("Community preview take-down", .serialized, .timeLimit(.minutes(1)))
struct CommunityPreviewTakedownTests {
    let transport = StubCommunityTransport()
    let queue: CommunityReviewQueue
    let listing = CommunityListing.stub()

    init() {
        queue = CommunityReviewQueue(transport: transport)
    }

    /// What holds the menu's button. Left on, nobody could try again.
    private var isTakingDown: Bool { listing.submissionID.map(queue.isDeciding) ?? true }

    @Test("an unlisting that left its submission behind is kept on the visit")
    func unlistedIsKeptOnTheVisit() async {
        transport.takeDownResult = .success(.unlisted(cleanupFailure: .unavailable("submission")))
        let session = CommunityPreviewSession(listing: listing)

        let outcome = await session.takeDown(in: queue)

        #expect(outcome == .unlisted(cleanupFailure: .unavailable("submission")))
        #expect(session.unlistedCleanupFailure == .unavailable("submission"))
        #expect(session.takeDownFailure == nil)
        #expect(!isTakingDown)
        #expect(transport.recording.takenDown == [
            .init(kind: .route, publishedID: "listing-1", submissionID: "submission-1"),
        ])
    }

    /// The hike is off everybody's list already, so "Couldn’t take it down"
    /// would be untrue.
    @Test("a second try that gets no further is still an unlisting, and not a failure to take it down")
    func aRetryThatFailsIsStillAnUnlisting() async {
        transport.takeDownResult = .success(.unlisted(cleanupFailure: .unavailable("submission")))
        let session = CommunityPreviewSession(listing: listing)
        _ = await session.takeDown(in: queue)
        session.unlistedCleanupFailure = nil

        transport.takeDownResult = .failure(.unreachable)
        let retried = await session.takeDown(in: queue)

        #expect(retried == .unlisted(cleanupFailure: .unreachable))
        #expect(session.unlistedCleanupFailure == .unreachable)
        #expect(session.takeDownFailure == nil)
    }

    @Test("a take-down that removed nothing is kept on the visit as a failure")
    func failureIsKeptOnTheVisit() async {
        transport.takeDownResult = .failure(.notPermitted)
        let session = CommunityPreviewSession(listing: listing)

        let outcome = await session.takeDown(in: queue)

        #expect(outcome == nil)
        #expect(session.takeDownFailure == .notPermitted)
        #expect(session.unlistedCleanupFailure == nil)
        #expect(!isTakingDown)
    }

    @Test("a complete take-down leaves nothing to report")
    func completeLeavesNothingToReport() async {
        let session = CommunityPreviewSession(listing: listing)

        let outcome = await session.takeDown(in: queue)

        #expect(outcome == .complete)
        #expect(session.takeDownFailure == nil)
        #expect(session.unlistedCleanupFailure == nil)
    }
}
