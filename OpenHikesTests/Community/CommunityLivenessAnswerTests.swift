//
//  CommunityLivenessAnswerTests.swift
//  OpenHikesTests
//
//  What the community button's alert is told by its two checks, and when a
//  *Reset* counts as refused.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community liveness answer")
struct CommunityLivenessAnswerTests {
    nonisolated private static let kinds: [CommunityUploadKind] = [.route, .photos]

    private let context: ModelContext

    init() throws {
        context = try Fixture.modelContext()
    }

    private func sentHike(_ kind: CommunityUploadKind, result: String?) -> Hike {
        let hike = Fixture.hike(in: context)
        hike[keyPath: kind.submission] = "sub-1"
        hike[keyPath: kind.result] = result
        return hike
    }

    private static func refuse(_: ModelContext) throws {
        throw CocoaError(.fileWriteNoPermission)
    }

    // MARK: The checks

    @Test("a published hike is live, gone or could not be asked about")
    func listing() async {
        let hike = sentHike(.route, result: "listing-1")
        let transport = StubCommunityTransport()

        transport.publicationResults = [.route: .success("listing-1")]
        #expect(await CommunityLivenessAnswer.forListing(of: hike, transport: transport) == .live)
        transport.publicationResults = [.route: .success(nil)]
        #expect(
            await CommunityLivenessAnswer.forListing(of: hike, transport: transport)
                == .takenDown(submissionID: "sub-1")
        )
        transport.publicationResults = [.route: .failure(.unreachable)]
        #expect(await CommunityLivenessAnswer.forListing(of: hike, transport: transport) == .failed)
    }

    @Test("a waiting upload is waiting, gone or could not be asked about", arguments: kinds)
    func waiting(kind: CommunityUploadKind) async {
        let hike = sentHike(kind, result: nil)
        let transport = StubCommunityTransport()

        #expect(await CommunityLivenessAnswer.forWaiting(kind, on: hike, transport: transport) == .waiting(kind))
        transport.holdsSubmissionResult = .success(false)
        #expect(
            await CommunityLivenessAnswer.forWaiting(kind, on: hike, transport: transport)
                == .gone(kind, submissionID: "sub-1")
        )
        transport.holdsSubmissionResult = .failure(CommunityFailure.unreachable)
        #expect(await CommunityLivenessAnswer.forWaiting(kind, on: hike, transport: transport) == .failed)
    }

    @Test("a waiting upload that went live is published", arguments: kinds)
    func published(kind: CommunityUploadKind) async {
        let hike = sentHike(kind, result: nil)
        let transport = StubCommunityTransport()
        transport.publicationResults = [kind: .success("result-1")]

        #expect(await CommunityLivenessAnswer.forWaiting(kind, on: hike, transport: transport) == .published(kind))
    }

    @Test("a question that no longer applies has no answer to show")
    func nothingToAsk() async {
        let hike = Fixture.hike(in: context)
        let transport = StubCommunityTransport()

        #expect(await CommunityLivenessAnswer.forListing(of: hike, transport: transport) == nil)
        for kind in Self.kinds {
            #expect(await CommunityLivenessAnswer.forWaiting(kind, on: hike, transport: transport) == nil)
        }
    }

    // MARK: Reset

    @Test("a reset forgets the upload the answer is about", arguments: kinds)
    func resets(kind: CommunityUploadKind) {
        let waiting = sentHike(kind, result: nil)
        #expect(CommunityLivenessAnswer.gone(kind, submissionID: "sub-1").reset(waiting))
        #expect(kind.state(of: waiting) == .notShared)

        let published = sentHike(.route, result: "listing-1")
        #expect(CommunityLivenessAnswer.takenDown(submissionID: "sub-1").reset(published))
        #expect(CommunityUploadKind.route.state(of: published) == .notShared)
    }

    @Test("a save the store refuses is a refusal, and the hike reads as it did", arguments: kinds)
    func refused(kind: CommunityUploadKind) {
        let waiting = sentHike(kind, result: nil)
        let gone = CommunityLivenessAnswer.gone(kind, submissionID: "sub-1")
        #expect(!gone.reset(waiting, save: Self.refuse))
        #expect(kind.state(of: waiting) == .awaitingReview)

        let published = sentHike(.route, result: "listing-1")
        #expect(!CommunityLivenessAnswer.takenDown(submissionID: "sub-1").reset(published, save: Self.refuse))
        #expect(CommunityUploadKind.route.state(of: published) == .published)
    }

    @Test("a reset that cannot read this device's own row is a refusal too", arguments: kinds)
    func unreadableRow(kind: CommunityUploadKind) {
        let waiting = sentHike(kind, result: nil)
        waiting.cachedLocalState = nil
        let isReset = HikeLocalState.$lookupFault.withValue(.init(CocoaError(.fileReadUnknown))) {
            CommunityLivenessAnswer.gone(kind, submissionID: "sub-1").reset(waiting)
        }
        #expect(!isReset)
        #expect(kind.state(of: waiting) == .awaitingReview)
    }

    /// The alert can stand open while another device's change arrives.
    @Test("an upload forgotten or sent again meanwhile is no refusal", arguments: kinds)
    func nothingLeftToForget(kind: CommunityUploadKind) {
        let gone = CommunityLivenessAnswer.gone(kind, submissionID: "sub-1")
        let forgotten = Fixture.hike(in: context)
        #expect(gone.reset(forgotten, save: Self.refuse))
        #expect(CommunityLivenessAnswer.takenDown(submissionID: "sub-1").reset(forgotten, save: Self.refuse))

        let resent = sentHike(kind, result: nil)
        resent[keyPath: kind.submission] = "sub-2"
        #expect(gone.reset(resent, save: Self.refuse))
        #expect(resent[keyPath: kind.submission] == "sub-2")
    }

    /// Reset and shared again on another device while the alert is up. No
    /// removal request could name that copy once the columns let go of it.
    @Test("a reset leaves the upload that took the place of the one that is gone", arguments: [nil, "listing-2"])
    func aNewerShareOutlivesTheReset(listingID: String?) async throws {
        let hike = sentHike(.route, result: "listing-1")
        let asked = await CommunityLivenessAnswer.forListing(of: hike, transport: StubCommunityTransport())
        let answer = try #require(asked)
        #expect(answer.offersReset)

        hike.communitySubmissionID = "sub-2"
        hike.communityListingID = listingID

        #expect(answer.reset(hike), "nothing is left to forget, which is no refusal")
        #expect(hike.communitySubmissionID == "sub-2")
        #expect(hike.communityListingID == listingID)
    }

    @Test("an answer that offers no reset forgets nothing", arguments: kinds)
    func onlyAGoneUploadIsForgotten(kind: CommunityUploadKind) {
        let hike = sentHike(kind, result: nil)
        for answer in [CommunityLivenessAnswer.failed, .live, .published(kind), .waiting(kind)] {
            #expect(answer.reset(hike))
        }
        #expect(kind.state(of: hike) == .awaitingReview)
    }
}
