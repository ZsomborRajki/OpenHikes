//
//  CommunityPublicationCheckTests.swift
//  OpenHikesTests
//
//  What the app is allowed to conclude about its own submission, and how few
//  requests it spends concluding it.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community publication")
struct CommunityPublicationCheckTests {
    private static func listing(id: String = "listing-1") -> CommunityListing {
        CommunityListing(
            id: id,
            submissionID: "submission-1",
            title: "Pilis Ridge",
            authorName: "Anna",
            authorID: "author-1",
            hikeDate: .now,
            distanceMeters: 1000,
            photoCount: 0,
            latitude: 47.7,
            longitude: 18.9,
            publishedAt: .now
        )
    }

    // MARK: The three states

    @Test("a hike is unshared, waiting, or published — and never anything else")
    func statesFollowTheTwoColumns() {
        #expect(
            CommunityPublicationState(submissionID: nil, listingID: nil) == .notShared
        )
        #expect(
            CommunityPublicationState(submissionID: "s", listingID: nil) == .awaitingReview
        )
        #expect(
            CommunityPublicationState(submissionID: "s", listingID: "l") == .published
        )
        #expect(
            CommunityPublicationState(submissionID: nil, listingID: "l") == .published,
            "a listing is positive evidence; a missing submission id is only an absence"
        )
    }

    /// A submission cannot be amended, so a second share is a second hike in
    /// the list.
    @Test("sharing again would duplicate in both states that already sent one")
    func duplicateWarningCoversBothSentStates() {
        #expect(!CommunityPublicationState.notShared.wouldDuplicate)
        #expect(CommunityPublicationState.awaitingReview.wouldDuplicate)
        #expect(CommunityPublicationState.published.wouldDuplicate)
    }

    // MARK: The check

    @Test("a published submission is recorded on the hike")
    func publishedSubmissionIsRecorded() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        let transport = StubCommunityTransport()
        transport.publicationResult = .success(Self.listing())

        let changed = await CommunityPublicationCheck.refresh(hike, transport: transport)

        #expect(changed)
        #expect(hike.communityListingID == "listing-1")
        #expect(transport.recording.publicationChecks == ["submission-1"])
    }

    /// No listing is not a refusal, so nothing written here may let the screen
    /// say more than *waiting*.
    @Test("no listing yet leaves the hike exactly as it was")
    func pendingSubmissionRecordsNothing() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        let transport = StubCommunityTransport()

        let changed = await CommunityPublicationCheck.refresh(hike, transport: transport)

        #expect(!changed)
        #expect(hike.communityListingID == nil)
        #expect(
            CommunityPublicationState(
                submissionID: hike.communitySubmissionID,
                listingID: hike.communityListingID
            ) == .awaitingReview
        )
    }

    /// This runs on every detail screen that appears.
    @Test("an unshared hike costs no request")
    func unsharedHikeAsksNothing() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let transport = StubCommunityTransport()

        let changed = await CommunityPublicationCheck.refresh(hike, transport: transport)

        #expect(!changed)
        #expect(transport.recording.publicationChecks.isEmpty)
    }

    /// Publication is one-way here (`Hike.communityListingID`), so the answer
    /// is not paid for again on every appearance.
    @Test("a hike already known published is never asked about again")
    func publishedHikeIsNotRechecked() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        hike.communityListingID = "listing-1"
        let transport = StubCommunityTransport()

        let changed = await CommunityPublicationCheck.refresh(hike, transport: transport)

        #expect(!changed)
        #expect(transport.recording.publicationChecks.isEmpty)
    }

    /// It runs because a screen appeared and nobody asked, so an offline phone
    /// says nothing.
    @Test("a failed check changes nothing and raises nothing")
    func failedCheckIsSilent() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        let transport = StubCommunityTransport()
        transport.publicationResult = .failure(.unreachable)

        let changed = await CommunityPublicationCheck.refresh(hike, transport: transport)

        #expect(!changed)
        #expect(hike.communityListingID == nil)
    }

    /// The listing is real all the same, so a refused commit costs one more
    /// check.
    @Test("a refused local commit still leaves the listing known in memory")
    func refusedCommitKeepsTheAnswer() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        let transport = StubCommunityTransport()
        transport.publicationResult = .success(Self.listing())

        let changed = await CommunityPublicationCheck.refresh(
            hike,
            transport: transport,
            save: { _ in throw CocoaError(.fileWriteNoPermission) }
        )

        #expect(changed)
        #expect(hike.communityListingID == "listing-1")
    }

    // MARK: A submission that changed underneath the check

    /// A re-share inside the await replaces the submission and clears the
    /// listing beside it. The old answer written back would read *published* of
    /// a copy no reviewer has seen, and the check skips a hike that has a
    /// listing, so the new submission would never be asked about.
    @Test("a re-share during the check is not overwritten by its answer")
    func reshareDuringTheCheckKeepsItsOwnState() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        let transport = StubCommunityTransport()
        transport.publicationResult = .success(Self.listing())
        let gate = AsyncGate()
        transport.beforePublicationReturns = { await gate.wait() }

        let check = Task { await CommunityPublicationCheck.refresh(hike, transport: transport) }
        await settleDelegateHop(until: "the check reaches the transport") {
            transport.recording.publicationChecks == ["submission-1"]
        }
        // In the shape `CommunityPublisher.share` writes it: a new submission,
        // and the old listing cleared beside it.
        hike.communitySubmissionID = "submission-2"
        hike.communityListingID = nil
        await gate.open()
        let changed = await check.value

        #expect(!changed)
        #expect(hike.communityListingID == nil)
        #expect(
            CommunityPublicationState(
                submissionID: hike.communitySubmissionID,
                listingID: hike.communityListingID
            ) == .awaitingReview
        )
    }

    @Test("the submission that replaced it is still asked about")
    func theReplacementSubmissionIsStillChecked() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        let transport = StubCommunityTransport()
        transport.publicationResult = .success(Self.listing())
        let gate = AsyncGate()
        transport.beforePublicationReturns = { await gate.wait() }

        let check = Task { await CommunityPublicationCheck.refresh(hike, transport: transport) }
        await settleDelegateHop(until: "the check reaches the transport") {
            transport.recording.publicationChecks == ["submission-1"]
        }
        hike.communitySubmissionID = "submission-2"
        await gate.open()
        _ = await check.value

        transport.beforePublicationReturns = nil
        transport.publicationResult = .success(Self.listing(id: "listing-2"))
        let changed = await CommunityPublicationCheck.refresh(hike, transport: transport)

        #expect(changed)
        #expect(hike.communityListingID == "listing-2")
        #expect(transport.recording.publicationChecks == ["submission-1", "submission-2"])
    }

    // MARK: Asking again, because somebody asked

    /// One `refresh` will not ask about.
    private static func publishedHike(in context: ModelContext) -> Hike {
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        hike.communityListingID = "listing-1"
        return hike
    }

    @Test("a listing that is still there comes back live")
    func stillListedReadsLive() async throws {
        let context = try Fixture.modelContext()
        let hike = Self.publishedHike(in: context)
        let transport = StubCommunityTransport()
        transport.publicationResult = .success(Self.listing())

        let liveness = try await CommunityPublicationCheck.liveness(
            of: hike,
            transport: transport
        )

        #expect(liveness == .live)
        #expect(hike.communityListingID == "listing-1", "asking is not deciding")
        #expect(hike.communitySubmissionID == "submission-1")
    }

    /// The `nil` that means *nobody has looked yet* to
    /// ``CommunityPublicationCheck/refresh`` means *it went away* here, because
    /// a listing was seen once.
    @Test("no listing, where one was seen before, reads as taken down")
    func missingListingReadsTakenDown() async throws {
        let context = try Fixture.modelContext()
        let hike = Self.publishedHike(in: context)
        let transport = StubCommunityTransport()
        transport.publicationResult = .success(nil)

        let liveness = try await CommunityPublicationCheck.liveness(
            of: hike,
            transport: transport
        )

        #expect(liveness == .takenDown)
        #expect(hike.communityListingID == "listing-1", "the screen confirms before anything moves")
    }

    @Test("a hike that was never published is not asked about at all")
    func unpublishedHikeAsksNothing() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        let transport = StubCommunityTransport()

        let liveness = try await CommunityPublicationCheck.liveness(
            of: hike,
            transport: transport
        )

        #expect(liveness == .notPublished)
        #expect(transport.recording.publicationChecks.isEmpty)
    }

    /// It ran because the hiker asked, so they are owed the failure.
    @Test("a failed ask throws, because this one was asked for")
    func failedAskThrows() async throws {
        let context = try Fixture.modelContext()
        let hike = Self.publishedHike(in: context)
        let transport = StubCommunityTransport()
        transport.publicationResult = .failure(.unreachable)

        await #expect(throws: CommunityFailure.unreachable) {
            try await CommunityPublicationCheck.liveness(of: hike, transport: transport)
        }
        #expect(hike.communityListingID == "listing-1")
    }

    // MARK: Forgetting one

    @Test("forgetting a publication clears both columns together")
    func forgettingClearsBothColumns() throws {
        let context = try Fixture.modelContext()
        let hike = Self.publishedHike(in: context)

        #expect(CommunityPublicationCheck.forgetPublication(hike))

        #expect(hike.communitySubmissionID == nil)
        #expect(hike.communityListingID == nil)
        #expect(
            CommunityPublicationState(
                submissionID: hike.communitySubmissionID,
                listingID: hike.communityListingID
            ) == .notShared
        )
    }

    /// With its submission id a hike is still a retread candidate, so clearing
    /// the listing alone would leave the hiker stuck.
    @Test("a forgotten hike stops blocking a re-record of the same walk")
    func forgottenHikeStopsBlockingARerecord() async throws {
        let context = try Fixture.modelContext()
        let published = Self.publishedHike(in: context)
        let fresh = Fixture.hike(in: context)
        let id = fresh.persistentModelID
        try context.save()

        #expect(
            try await !CommunityPublishingCheck.alreadyShared(in: context.container, excluding: id).isEmpty,
            "the published walk is a retread candidate while it remembers its submission"
        )

        CommunityPublicationCheck.forgetPublication(published)

        #expect(try await CommunityPublishingCheck.alreadyShared(in: context.container, excluding: id).isEmpty)
    }

    @Test("forgetting a hike that was never shared writes nothing")
    func forgettingAnUnsharedHikeWritesNothing() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        #expect(!CommunityPublicationCheck.forgetPublication(hike))
    }

    /// Nothing asks again about a hike with no submission id, so the caller has
    /// to be told.
    @Test("a refused commit reports the failure rather than swallowing it")
    func refusedForgetIsReported() throws {
        let context = try Fixture.modelContext()
        let hike = Self.publishedHike(in: context)

        let forgotten = CommunityPublicationCheck.forgetPublication(
            hike,
            save: { _ in throw CocoaError(.fileWriteNoPermission) }
        )

        #expect(!forgotten)
    }

    /// The columns are cleared before the save is tried. Left cleared in the
    /// context, they would make the refused reset durable with the next
    /// unrelated save.
    @Test("a refused commit leaves the hike published, now and after the next save")
    func refusedForgetRestoresBothColumns() throws {
        let container = try Fixture.modelContainer()
        let context = ModelContext(container)
        let hike = Self.publishedHike(in: context)
        try context.save()

        let forgotten = CommunityPublicationCheck.forgetPublication(
            hike,
            save: { _ in throw CocoaError(.fileWriteNoPermission) }
        )

        #expect(!forgotten)
        #expect(hike.communitySubmissionID == "submission-1")
        #expect(hike.communityListingID == "listing-1")

        try context.save()

        let fresh = ModelContext(container)
        let reloaded = try #require(fresh.fetch(FetchDescriptor<Hike>()).first)
        #expect(reloaded.communitySubmissionID == "submission-1")
        #expect(reloaded.communityListingID == "listing-1")
    }

    /// Why the restore is two assignments and not `rollback()`, which would
    /// discard whatever else the hiker changed since the last save.
    @Test("a refused commit puts back the two columns and discards nothing else")
    func refusedForgetKeepsOtherEdits() throws {
        let container = try Fixture.modelContainer()
        let context = ModelContext(container)
        let hike = Self.publishedHike(in: context)
        try context.save()
        hike.title = "Renamed on the way"

        let forgotten = CommunityPublicationCheck.forgetPublication(
            hike,
            save: { _ in throw CocoaError(.fileWriteNoPermission) }
        )

        #expect(!forgotten)
        #expect(hike.title == "Renamed on the way")

        try context.save()

        let fresh = ModelContext(container)
        let reloaded = try #require(fresh.fetch(FetchDescriptor<Hike>()).first)
        #expect(reloaded.title == "Renamed on the way")
        #expect(reloaded.communitySubmissionID == "submission-1")
        #expect(reloaded.communityListingID == "listing-1")
    }
}
