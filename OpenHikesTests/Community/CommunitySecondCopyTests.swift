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

    /// The edit was made while the hike named the first copy, and the second
    /// was sent before this device knew of that one.
    @Test("the note that the shared copy shows the old route goes over to the second copy")
    func editedSince() async {
        let hike = twiceShared()
        var edit = RouteEdit()
        edit.editedUnderSubmissionID = Self.firstID
        hike.routeEdit = edit
        transport.goneSubmissions = [Self.firstID]
        transport.listingsBySubmission = [Self.secondID: "listing-here"]

        #expect(await CommunityLivenessAnswer.forListing(of: hike, transport: transport) == .live)

        #expect(hike.isSharedCopyOutOfDate)
    }

    // MARK: A reset on another device

    @Test("a hike reset elsewhere takes up the copy that is still there as it opens")
    func takenUpOnOpening() async {
        let hike = twiceShared(named: nil, listing: nil)
        transport.listingsBySubmission = [Self.secondID: "listing-here"]

        await open(hike)

        #expect(hike.communitySubmissionID == Self.secondID)
        #expect(hike.communityListingID == "listing-here")
    }

    @Test("a copy that is gone too is let go of as the hike opens, and is asked about once")
    func letGoOnOpening() async {
        let hike = twiceShared(named: nil, listing: nil)
        transport.goneSubmissions = [Self.secondID]

        await open(hike)
        await open(hike)

        #expect(hike.sentCommunityPhotos.isEmpty)
        #expect(CommunityUploadKind.route.state(of: hike) == .notShared)
        #expect(transport.recording.submissionChecks == [Self.secondID])
    }

    /// The button's task runs again at every pop of a screen over the hike's.
    @Test("a failed question keeps the name, and is put again only at the next opening")
    func failedOnOpening() async {
        let hike = twiceShared(named: nil, listing: nil)
        transport.holdsSubmissionResult = .failure(CommunityFailure.unreachable)
        let session = CommunityButtonSession()

        await session.lookForSecondCopy(of: hike, transport: transport)
        await session.lookForSecondCopy(of: hike, transport: transport)

        #expect(hike.communitySubmissionID == nil)
        #expect(hike.sentCommunityPhotos.map(\.submissionID) == [Self.secondID])
        #expect(transport.recording.submissionChecks == [Self.secondID])

        await open(hike)
        #expect(transport.recording.submissionChecks == [Self.secondID, Self.secondID])
    }

    @Test("a question that a pushed screen cancelled is put again once that screen is popped")
    func cancelledOnOpening() async {
        let hike = twiceShared(named: nil, listing: nil)
        let gate = TestGate()
        transport.holdsSubmissionResult = .failure(CancellationError())
        transport.beforeHoldsSubmissionReturns = { await gate.wait() }
        let session = CommunityButtonSession()

        let first = Task { await session.lookForSecondCopy(of: hike, transport: transport) }
        await settleDelegateHop(until: "the question to be out") { gate.isHolding }
        first.cancel()
        gate.open()
        await first.value

        transport.holdsSubmissionResult = .success(true)
        await session.lookForSecondCopy(of: hike, transport: transport)
        #expect(hike.communitySubmissionID == Self.secondID)
    }

    @Test("a copy whose upload may still land is left to Finish Sending")
    func unansweredCopy() async {
        let hike = twiceShared(named: nil, listing: nil)
        transport.goneSubmissions = [Self.secondID]
        hike.unansweredUpload = UnansweredCommunityUpload(
            submissionID: Self.secondID,
            photoIDs: [],
            lastSentAt: .now
        )

        await open(hike)

        #expect(hike.sentCommunityPhotos.map(\.submissionID) == [Self.secondID])
        #expect(transport.recording.publicationChecks.isEmpty)
        #expect(transport.recording.submissionChecks.isEmpty)
    }

    @Test("a hike deleted while the question is out is left alone")
    func deletedMeanwhile() async throws {
        let hike = twiceShared(named: nil, listing: nil)
        try context.save()
        let gate = TestGate()
        transport.beforeHoldsSubmissionReturns = { await gate.wait() }

        let look = Task { await open(hike) }
        await settleDelegateHop(until: "the question to be out") { gate.isHolding }
        context.delete(hike)
        try context.save()
        gate.open()
        await look.value

        #expect(!hike.isAttached)
        #expect(!context.hasChanges)
    }

    @Test("opening a hike that names a copy, or was never shared, asks nothing of this")
    func nothingToAsk() async {
        for hike in [twiceShared(), Fixture.hike(in: context)] { await open(hike) }
        #expect(transport.recording.publicationChecks.isEmpty)
        #expect(transport.recording.submissionChecks.isEmpty)
    }

    /// What the button asks as the hike's screen opens.
    private func open(_ hike: Hike) async {
        await CommunityButtonSession().lookForSecondCopy(of: hike, transport: transport)
    }
}
