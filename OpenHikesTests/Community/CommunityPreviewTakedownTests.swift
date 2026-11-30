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
    let listing = CommunityListing.stub()

    @Test("an unlisting that left its submission behind is kept on the visit")
    func unlistedIsKeptOnTheVisit() async {
        transport.takeDownResult = .success(.unlisted(cleanupFailure: .unavailable("submission")))
        let session = CommunityPreviewSession(listing: listing)

        let outcome = await session.takeDown(through: transport)

        #expect(outcome == .unlisted(cleanupFailure: .unavailable("submission")))
        #expect(session.unlistedCleanupFailure == .unavailable("submission"))
        #expect(session.takeDownFailure == nil)
        #expect(!session.isTakingDown)
        #expect(transport.recording.takenDown == [listing.id])
    }

    @Test("a take-down that removed nothing is kept on the visit as a failure")
    func failureIsKeptOnTheVisit() async {
        transport.takeDownResult = .failure(.notPermitted)
        let session = CommunityPreviewSession(listing: listing)

        let outcome = await session.takeDown(through: transport)

        #expect(outcome == nil)
        #expect(session.takeDownFailure == .notPermitted)
        #expect(session.unlistedCleanupFailure == nil)
        #expect(!session.isTakingDown)
    }

    @Test("a complete take-down leaves nothing to report")
    func completeLeavesNothingToReport() async {
        let session = CommunityPreviewSession(listing: listing)

        let outcome = await session.takeDown(through: transport)

        #expect(outcome == .complete)
        #expect(session.takeDownFailure == nil)
        #expect(session.unlistedCleanupFailure == nil)
    }
}
