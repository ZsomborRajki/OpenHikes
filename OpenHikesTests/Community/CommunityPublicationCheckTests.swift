//
//  CommunityPublicationCheckTests.swift
//  OpenHikesTests
//
//  What the app is allowed to conclude about something it sent, a hike and
//  contributed photographs alike, and how few requests it spends concluding it.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community publication")
struct CommunityPublicationCheckTests {
    nonisolated private static let kinds: [CommunityUploadKind] = [.route, .photos]

    private static func sentHike(_ kind: CommunityUploadKind, in context: ModelContext) -> Hike {
        let hike = Fixture.hike(in: context)
        hike[keyPath: kind.submission] = "sub-1"
        return hike
    }

    /// Answers that an upload of `kind`, and no other, was published.
    private static func publish(
        _ kind: CommunityUploadKind,
        through transport: StubCommunityTransport,
        as resultID: String = "result-1"
    ) {
        switch kind {
        case .route: transport.publicationResult = .success(listing(id: resultID))
        case .photos: transport.contributionResult = .success(resultID)
        }
    }

    /// The submissions a check asked about, of either kind.
    private static func checks(on transport: StubCommunityTransport) -> [String] {
        transport.recording.publicationChecks + transport.recording.contributionChecks
    }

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

    @Test("an upload is unshared, waiting, or published — and never anything else", arguments: kinds)
    func statesFollowTheTwoColumns(kind: CommunityUploadKind) throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        #expect(kind.state(of: hike) == .notShared)

        hike[keyPath: kind.submission] = "sub-1"
        #expect(kind.state(of: hike) == .awaitingReview)

        hike[keyPath: kind.result] = "result-1"
        #expect(kind.state(of: hike) == .published)

        hike[keyPath: kind.submission] = nil
        #expect(
            kind.state(of: hike) == .published,
            "a published record is positive evidence; a missing submission id is only an absence"
        )
    }

    /// Written by name, because a kind that named the wrong column would write
    /// and read the same one.
    @Test("a hike and its photographs are read from columns of their own")
    func eachKindHasItsOwnColumns() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        hike.communityPhotoSubmissionID = "photos-1"
        #expect(CommunityUploadKind.photos.state(of: hike) == .awaitingReview)
        #expect(CommunityUploadKind.route.state(of: hike) == .notShared)

        hike.communitySubmissionID = "hike-1"
        hike.communityListingID = "listing-1"
        #expect(CommunityUploadKind.route.state(of: hike) == .published)
        #expect(CommunityUploadKind.photos.state(of: hike) == .awaitingReview)

        hike.communityPhotoContributionID = "contribution-1"
        #expect(CommunityUploadKind.photos.state(of: hike) == .published)
    }

    /// A submission cannot be amended, so a second set stands beside the first.
    @Test("the photograph form warns of a second set, whether or not the first was reviewed")
    func photoFormWarnsOfASecondSet() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "hike-1"
        hike.communityListingID = "listing-1"
        #expect(!CommunityPhotoShareSheet.isSecondSet(from: hike), "only the hike was sent")

        hike.communityPhotoSubmissionID = "photos-1"
        #expect(CommunityPhotoShareSheet.isSecondSet(from: hike))
        hike.communityPhotoContributionID = "contribution-1"
        #expect(CommunityPhotoShareSheet.isSecondSet(from: hike))
    }

    // MARK: The check

    @Test("a published submission is recorded on the hike", arguments: kinds)
    func publishedSubmissionIsRecorded(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Self.sentHike(kind, in: context)
        let transport = StubCommunityTransport()
        Self.publish(kind, through: transport)

        let changed = await CommunityUploadCheck.refresh(kind, of: hike, transport: transport)

        #expect(changed)
        #expect(hike[keyPath: kind.result] == "result-1")
        #expect(Self.checks(on: transport) == ["sub-1"])
    }

    /// No published record is not a refusal, so nothing written here may let
    /// the screen say more than *waiting*.
    @Test("no published record yet leaves the hike exactly as it was", arguments: kinds)
    func pendingSubmissionRecordsNothing(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Self.sentHike(kind, in: context)

        let changed = await CommunityUploadCheck.refresh(kind, of: hike, transport: StubCommunityTransport())

        #expect(!changed)
        #expect(kind.state(of: hike) == .awaitingReview)
    }

    /// This runs on every detail screen that appears, and publication is
    /// one-way here (`Hike.communityListingID`).
    @Test("a hike that sent nothing, or is known published, costs no request", arguments: kinds)
    func settledHikesAskNothing(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let never = Fixture.hike(in: context)
        let live = Self.sentHike(kind, in: context)
        live[keyPath: kind.result] = "result-1"
        let transport = StubCommunityTransport()

        for hike in [never, live] {
            #expect(await !CommunityUploadCheck.refresh(kind, of: hike, transport: transport))
        }
        #expect(Self.checks(on: transport).isEmpty)
    }

    /// It runs because a screen appeared and nobody asked, so an offline phone
    /// says nothing.
    @Test("a failed check changes nothing and raises nothing", arguments: kinds)
    func failedCheckIsSilent(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Self.sentHike(kind, in: context)
        let transport = StubCommunityTransport()
        transport.publicationResult = .failure(.unreachable)
        transport.contributionResult = .failure(.unreachable)

        let changed = await CommunityUploadCheck.refresh(kind, of: hike, transport: transport)

        #expect(!changed)
        #expect(kind.state(of: hike) == .awaitingReview)
        #expect(Self.checks(on: transport) == ["sub-1"])
    }

    /// The published record is real all the same, so a refused commit costs one
    /// more check.
    @Test("a refused local commit still leaves the published record known in memory", arguments: kinds)
    func refusedCommitKeepsTheAnswer(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Self.sentHike(kind, in: context)
        let transport = StubCommunityTransport()
        Self.publish(kind, through: transport)

        let changed = await CommunityUploadCheck.refresh(kind, of: hike, transport: transport) { _ in
            throw CocoaError(.fileWriteNoPermission)
        }

        #expect(changed)
        #expect(hike[keyPath: kind.result] == "result-1")
    }

    /// A second send inside the await replaces the submission. The old answer
    /// written beside it would read *published* of a copy no reviewer has seen,
    /// and the check skips a hike that has a result, so the new submission would
    /// never be asked about.
    @Test("a second send during the check is not overwritten by its answer", arguments: kinds)
    func secondSendDuringTheCheckKeepsItsOwnState(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Self.sentHike(kind, in: context)
        let transport = StubCommunityTransport()
        Self.publish(kind, through: transport)
        let gate = AsyncGate()
        transport.beforePublicationReturns = { await gate.wait() }
        transport.beforeContributionReturns = { await gate.wait() }

        let check = Task { await CommunityUploadCheck.refresh(kind, of: hike, transport: transport) }
        await settleDelegateHop(until: "the check reaches the transport") {
            Self.checks(on: transport) == ["sub-1"]
        }
        hike[keyPath: kind.submission] = "sub-2"
        await gate.open()

        #expect(await !check.value)
        #expect(kind.state(of: hike) == .awaitingReview)

        Self.publish(kind, through: transport, as: "result-2")
        #expect(await CommunityUploadCheck.refresh(kind, of: hike, transport: transport))
        #expect(hike[keyPath: kind.result] == "result-2")
        #expect(Self.checks(on: transport) == ["sub-1", "sub-2"])
    }

    // MARK: Asking again, because somebody asked

    /// One ``CommunityUploadCheck/refresh(_:of:transport:save:)`` will not ask
    /// about.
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
    /// ``CommunityUploadCheck/refresh(_:of:transport:save:)`` means *it went
    /// away* here, because a listing was seen once.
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
        #expect(CommunityUploadKind.route.state(of: hike) == .notShared)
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
