//
//  CommunitySecondCopyTests.swift
//  OpenHikesTests
//
//  A hike that two devices shared, once the copy its columns name is gone: the
//  other may still be public, and only this device's list names it.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("A hike's second community copy")
struct CommunitySecondCopyTests {
    private static let firstID = "sub-elsewhere"
    private static let secondID = "sub-here"

    private let context: ModelContext
    private let transport = StubCommunityTransport()

    init() throws {
        context = try Fixture.modelContext()
    }

    /// A hike whose columns name `named`, and whose second copy this device
    /// sent with a photograph.
    private func twiceShared(named: String? = firstID, listing: String? = "listing-elsewhere") -> Hike {
        let hike = Fixture.hike(in: context)
        let photo = HikePhoto()
        hike.photos = [photo]
        CommunityPublisher.markSent([photo.id], by: Self.secondID, as: .route, on: hike, at: .now)
        hike.communitySubmissionID = named
        hike.communityListingID = listing
        return hike
    }

    // MARK: The hiker's check

    @Test("a published second copy takes the place of a listing that is gone")
    func publishedSecondCopy() async throws {
        let hike = twiceShared()
        transport.goneSubmissions = [Self.firstID]
        transport.listingsBySubmission = [Self.secondID: "listing-here"]

        #expect(await CommunityLivenessAnswer.forListing(of: hike, transport: transport) == .live)

        #expect(hike.communitySubmissionID == Self.secondID)
        #expect(hike.communityListingID == "listing-here")
        let request = try #require(CommunityWithdrawal(hike: hike))
        #expect(request.submissionID == Self.secondID)
        #expect(request.listingID == "listing-here")
        #expect(request.others.isEmpty)
        #expect(HikeDeletionPrompt(hike: hike).removalRequests == [request])
        #expect(!context.hasChanges)
    }

    @Test("a second copy that is still waiting is what the hike waits for", arguments: [nil, "listing-elsewhere"])
    func waitingSecondCopy(listing: String?) async {
        let hike = twiceShared(listing: listing)
        transport.goneSubmissions = [Self.firstID]

        let answer = listing == nil
            ? await CommunityLivenessAnswer.forWaiting(.route, on: hike, transport: transport)
            : await CommunityLivenessAnswer.forListing(of: hike, transport: transport)

        #expect(answer == .waiting(.route))
        #expect(hike.communitySubmissionID == Self.secondID)
        #expect(CommunityUploadKind.route.state(of: hike) == .awaitingReview)
    }

    /// A query can miss a listing for a while, and only the server's word on the
    /// record itself lets go of its name.
    @Test("a first copy whose record is still there stays named beside the second")
    func firstCopyStaysNamed() async throws {
        let hike = twiceShared()
        transport.listingsBySubmission = [Self.secondID: "listing-here"]

        #expect(await CommunityLivenessAnswer.forListing(of: hike, transport: transport) == .live)

        let request = try #require(CommunityWithdrawal(hike: hike))
        #expect(request.submissionID == Self.secondID)
        #expect(request.others.map(\.submissionID) == [Self.firstID])
    }

    @Test("with both copies gone, a reset leaves the hike to be shared again", arguments: [nil, "listing-elsewhere"])
    func bothGone(listing: String?) async throws {
        let hike = twiceShared(listing: listing)
        transport.goneSubmissions = [Self.firstID, Self.secondID]

        let asked = listing == nil
            ? await CommunityLivenessAnswer.forWaiting(.route, on: hike, transport: transport)
            : await CommunityLivenessAnswer.forListing(of: hike, transport: transport)
        let answer = try #require(asked)
        #expect(answer.offersReset)
        #expect(hike.communitySubmissionID == Self.firstID, "the hiker confirms before the columns move")

        #expect(answer.reset(hike))
        #expect(CommunityUploadKind.route.state(of: hike) == .notShared)
        #expect(hike.sentCommunityPhotos.isEmpty)
        #expect(CommunityPublisher.alreadySentPhotoIDs(of: hike).isEmpty)
    }

    @Test("a failed question about the second copy changes nothing and offers no reset")
    func failedQuestion() async {
        let hike = twiceShared()
        let listed = hike.sentCommunityPhotos
        transport.holdsSubmissionResult = .failure(CommunityFailure.unreachable)

        #expect(await CommunityLivenessAnswer.forListing(of: hike, transport: transport) == .failed)

        #expect(hike.communitySubmissionID == Self.firstID)
        #expect(hike.communityListingID == "listing-elsewhere")
        #expect(hike.sentCommunityPhotos == listed)
    }

    @Test("a hike shared again while the question is out keeps the newer copy")
    func sharedAgainMeanwhile() async {
        let hike = twiceShared()
        transport.goneSubmissions = [Self.firstID]
        let gate = TestGate()
        transport.beforeHoldsSubmissionReturns = { await gate.wait() }

        let check = Task { await CommunityLivenessAnswer.forListing(of: hike, transport: transport) }
        await settleDelegateHop(until: "the question to be out") { gate.isHolding }
        hike.communitySubmissionID = "sub-3"
        hike.communityListingID = nil
        gate.open()

        #expect(await check.value == nil)
        #expect(hike.communitySubmissionID == "sub-3")
        #expect(hike.sentCommunityPhotos.map(\.submissionID) == [Self.secondID])
    }

    // MARK: A reset on another device

    @Test("a hike reset elsewhere takes up the copy that is still there as it opens")
    func takenUpOnOpening() async {
        let hike = twiceShared(named: nil, listing: nil)
        transport.listingsBySubmission = [Self.secondID: "listing-here"]

        #expect(await CommunitySecondCopy.takeUpIfUnshared(on: hike, transport: transport))

        #expect(hike.communitySubmissionID == Self.secondID)
        #expect(hike.communityListingID == "listing-here")
    }

    @Test("a copy that is gone too is let go of as the hike opens, and is asked about once")
    func letGoOnOpening() async {
        let hike = twiceShared(named: nil, listing: nil)
        transport.goneSubmissions = [Self.secondID]

        for _ in 0..<2 {
            #expect(await !CommunitySecondCopy.takeUpIfUnshared(on: hike, transport: transport))
        }

        #expect(hike.sentCommunityPhotos.isEmpty)
        #expect(CommunityUploadKind.route.state(of: hike) == .notShared)
        #expect(transport.recording.submissionChecks == [Self.secondID])
    }

    @Test("a failed question as the hike opens keeps the name for the next time")
    func failedOnOpening() async {
        let hike = twiceShared(named: nil, listing: nil)
        transport.holdsSubmissionResult = .failure(CommunityFailure.unreachable)

        #expect(await !CommunitySecondCopy.takeUpIfUnshared(on: hike, transport: transport))

        #expect(hike.communitySubmissionID == nil)
        #expect(hike.sentCommunityPhotos.map(\.submissionID) == [Self.secondID])
    }

    @Test("opening a hike that names a copy, or was never shared, asks nothing of this")
    func nothingToAsk() async {
        for hike in [twiceShared(), Fixture.hike(in: context)] {
            #expect(await !CommunitySecondCopy.takeUpIfUnshared(on: hike, transport: transport))
        }
        #expect(transport.recording.publicationChecks.isEmpty)
        #expect(transport.recording.submissionChecks.isEmpty)
    }
}
