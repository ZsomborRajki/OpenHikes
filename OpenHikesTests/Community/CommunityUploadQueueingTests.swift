//
//  CommunityUploadQueueingTests.swift
//  OpenHikesTests
//
//  What a hike remembers when its upload landed and its review notice did not,
//  and what finishing that upload sends. **An upload that reached the public
//  database is never sent twice**, so a finish asserts what the transport was
//  *not* asked to do as well. ``CloudKitCommunityTransportQueueingTests`` holds
//  the two saves themselves.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community upload queueing")
struct CommunityUploadQueueingTests {
    // MARK: A hike whose notice failed

    /// The upload is a public record by now, and its name is the only handle
    /// the hiker has on it.
    @Test("a hike whose notice fails keeps the submission that landed")
    func routeNoticeFailureKeepsTheSubmission() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let transport = stubFailingTheNotice(submissionID: "submission-7")

        let outcome = await CommunityPublisher.share(hike, authorName: "Anna", transport: transport)

        #expect(outcome == .unfinished(.unreachable))
        #expect(hike.communitySubmissionID == "submission-7")
        #expect(hike.unqueuedSubmissionID == "submission-7")
        #expect(hike.pendingCommunityQueueing == "submission-7")
        let recording = transport.recording
        #expect(recording.submissions.count == 1)
        #expect(recording.queueAttempts == [.route: ["submission-7"]])
    }

    /// The photographs went up too. Unmarked, they would be offered again, and
    /// a second copy in a gallery is there for good.
    @Test("the photographs that went up are marked sent even though the notice failed")
    func routeNoticeFailureStillMarksThePhotosSent() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = stubFailingTheNotice(submissionID: "submission-7")

        let outcome = await CommunityPublisher.share(
            hike,
            authorName: "Anna",
            transport: transport,
            store: sandbox.store
        )

        #expect(outcome == .unfinished(.unreachable))
        #expect(hike.photos.count == 2)
        #expect(hike.photos.allSatisfy { $0.sentToCommunityAt != nil })
    }

    /// Kept apart, or the share button of a trail that is both would offer to
    /// finish an upload of the wrong kind.
    @Test("a contribution whose notice fails is remembered apart from the hike's own upload")
    func photoNoticeFailureKeepsTheSubmission() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = stubFailingTheNotice(submissionID: "photo-submission-7")

        let outcome = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: transport,
            store: sandbox.store
        )

        #expect(outcome == .unfinished(.unreachable))
        #expect(hike.communityPhotoSubmissionID == "photo-submission-7")
        #expect(hike.unqueuedPhotoSubmissionID == "photo-submission-7")
        #expect(hike.pendingCommunityPhotoQueueing == "photo-submission-7")
        #expect(hike.communitySubmissionID == nil)
        #expect(hike.unqueuedSubmissionID == nil)
        #expect(hike.pendingCommunityQueueing == nil)
        let recording = transport.recording
        #expect(recording.photoDrafts.count == 1)
        #expect(recording.queueAttempts == [.photos: ["photo-submission-7"]])
        #expect(hike.photos.allSatisfy { $0.sentToCommunityAt != nil })
    }

    // MARK: Finishing a hike

    @Test("finishing a hike queues the upload that is already there")
    func finishingARouteQueuesTheSameSubmission() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let transport = stubFailingTheNotice(submissionID: "submission-7")
        _ = await CommunityPublisher.share(hike, authorName: "Anna", transport: transport)

        let outcome = await CommunityUploadQueueing.finish(.route, hike: hike, transport: transport)

        #expect(outcome == .submitted)
        #expect(hike.pendingCommunityQueueing == nil)
        #expect(hike.unqueuedSubmissionID == nil)
        // Kept, or the share form would offer to send the hike again.
        #expect(hike.communitySubmissionID == "submission-7")
        let recording = transport.recording
        #expect(recording.submissions.count == 1)
        #expect(recording.queueAttempts == [.route: ["submission-7", "submission-7"]])
    }

    @Test("a retry that fails leaves the hike exactly as unfinished as before")
    func failedFinishKeepsTheMarker() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let transport = stubFailingTheNotice(
            submissionID: "submission-7",
            script: [.unreachable, .unreachable]
        )
        _ = await CommunityPublisher.share(hike, authorName: "Anna", transport: transport)

        let refused = await CommunityUploadQueueing.finish(.route, hike: hike, transport: transport)

        #expect(refused == .unfinished(.unreachable))
        #expect(hike.pendingCommunityQueueing == "submission-7")
        #expect(hike.communitySubmissionID == "submission-7")

        let accepted = await CommunityUploadQueueing.finish(.route, hike: hike, transport: transport)

        #expect(accepted == .submitted)
        #expect(hike.pendingCommunityQueueing == nil)
        let recording = transport.recording
        #expect(recording.submissions.count == 1)
        #expect(recording.queueAttempts == [.route: ["submission-7", "submission-7", "submission-7"]])
    }

    /// The marker is a column in the device-local store, and a fresh context
    /// over the same stores stands in for a relaunch.
    @Test("an unfinished upload is still finishable after a relaunch")
    func finishingSurvivesARelaunch() async throws {
        let container = try Fixture.modelContainer()
        let id: UUID
        do {
            let context = ModelContext(container)
            let hike = Fixture.hike(in: context)
            let transport = stubFailingTheNotice(submissionID: "submission-7")
            let outcome = await CommunityPublisher.share(hike, authorName: "Anna", transport: transport)
            #expect(outcome == .unfinished(.unreachable))
            id = hike.id
        }

        let context = ModelContext(container)
        let hike = try #require(
            try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })).first
        )
        #expect(hike.pendingCommunityQueueing == "submission-7")

        let transport = StubCommunityTransport()
        let outcome = await CommunityUploadQueueing.finish(.route, hike: hike, transport: transport)

        #expect(outcome == .submitted)
        #expect(hike.pendingCommunityQueueing == nil)
        let recording = transport.recording
        #expect(recording.submissions.isEmpty)
        #expect(recording.queueAttempts == [.route: ["submission-7"]])
    }

    /// The marker and the mirrored column are in different stores, and one
    /// commit can land without the other.
    @Test("a marker with no mirrored column is enough to finish from, and restores the column")
    func markerAloneIsEnough() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.unqueuedSubmissionID = "submission-7"
        #expect(hike.communitySubmissionID == nil)
        #expect(hike.pendingCommunityQueueing == "submission-7")
        let transport = StubCommunityTransport()

        let outcome = await CommunityUploadQueueing.finish(.route, hike: hike, transport: transport)

        #expect(outcome == .submitted)
        #expect(hike.communitySubmissionID == "submission-7")
        #expect(hike.pendingCommunityQueueing == nil)
        #expect(transport.recording.submissions.isEmpty)
    }

    // MARK: A marker that has gone stale

    /// What another device leaves behind when it finished the upload first. A
    /// listing means that a reviewer has seen it.
    @Test("a marker is stale once the listing exists")
    func listingMakesTheMarkerStale() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-7"
        hike.communityListingID = "listing-7"
        hike.unqueuedSubmissionID = "submission-7"
        let transport = StubCommunityTransport()

        #expect(hike.pendingCommunityQueueing == nil)
        let outcome = await CommunityUploadQueueing.finish(.route, hike: hike, transport: transport)

        #expect(outcome == .submitted)
        let recording = transport.recording
        #expect(recording.queueAttempts.isEmpty)
        #expect(recording.publicationChecks.isEmpty)
    }

    /// Finishing it would queue an upload that is no longer this hike's.
    @Test("a marker is stale once a different submission has replaced it")
    func replacedSubmissionMakesTheMarkerStale() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-8"
        hike.unqueuedSubmissionID = "submission-7"

        #expect(hike.pendingCommunityQueueing == nil)
        #expect(CommunityUploadKind.unfinished(of: hike) == nil)
    }

    /// Asked before the notice is sent: one for a hike that is already live
    /// would be work in the queue for nobody.
    @Test("a hike that is already live is not queued again")
    func liveHikeIsNotQueuedAgain() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let transport = stubFailingTheNotice(submissionID: "submission-7")
        _ = await CommunityPublisher.share(hike, authorName: "Anna", transport: transport)
        transport.publicationResults[.route] = .success("listing-7")

        let outcome = await CommunityUploadQueueing.finish(.route, hike: hike, transport: transport)

        #expect(outcome == .submitted)
        #expect(hike.communityListingID == "listing-7")
        #expect(hike.pendingCommunityQueueing == nil)
        #expect(transport.recording.queueAttempts == [.route: ["submission-7"]])
    }

    /// Declined, or deleted by a reviewer in the meantime. A hike can be sent
    /// again only once it reads as unshared.
    @Test("a submission that no longer exists releases the hike")
    func vanishedSubmissionReleasesTheHike() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let transport = stubFailingTheNotice(
            submissionID: "submission-7",
            script: [.unreachable, .uploadGone]
        )
        _ = await CommunityPublisher.share(hike, authorName: "Anna", transport: transport)

        let outcome = await CommunityUploadQueueing.finish(.route, hike: hike, transport: transport)

        #expect(outcome == .refused(.uploadGone))
        #expect(hike.communitySubmissionID == nil)
        #expect(hike.unqueuedSubmissionID == nil)
        #expect(hike.pendingCommunityQueueing == nil)
    }

    // MARK: Finishing a contribution

    @Test("finishing a contribution queues the upload that is already there")
    func finishingAContributionQueuesTheSameSubmission() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = stubFailingTheNotice(submissionID: "photo-submission-7")
        _ = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: transport,
            store: sandbox.store
        )

        let outcome = await CommunityUploadQueueing.finish(.photos, hike: hike, transport: transport)

        #expect(outcome == .submitted)
        #expect(hike.pendingCommunityPhotoQueueing == nil)
        #expect(hike.unqueuedPhotoSubmissionID == nil)
        #expect(hike.communityPhotoSubmissionID == "photo-submission-7")
        let recording = transport.recording
        #expect(recording.photoDrafts.count == 1)
        #expect(recording.queueAttempts == [.photos: ["photo-submission-7", "photo-submission-7"]])
    }

    @Test("a contribution that is already published is not queued again")
    func publishedContributionIsNotQueuedAgain() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = stubFailingTheNotice(submissionID: "photo-submission-7")
        _ = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: transport,
            store: sandbox.store
        )
        transport.publicationResults[.photos] = .success("contribution-9")

        let outcome = await CommunityUploadQueueing.finish(.photos, hike: hike, transport: transport)

        #expect(outcome == .submitted)
        #expect(hike.communityPhotoContributionID == "contribution-9")
        #expect(hike.pendingCommunityPhotoQueueing == nil)
        #expect(transport.recording.queueAttempts == [.photos: ["photo-submission-7"]])
    }

    @Test("a contribution that no longer exists releases the hike")
    func vanishedContributionReleasesTheHike() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = stubFailingTheNotice(
            submissionID: "photo-submission-7",
            script: [.unreachable, .uploadGone]
        )
        _ = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: transport,
            store: sandbox.store
        )

        let outcome = await CommunityUploadQueueing.finish(.photos, hike: hike, transport: transport)

        #expect(outcome == .refused(.uploadGone))
        #expect(hike.communityPhotoSubmissionID == nil)
        #expect(hike.unqueuedPhotoSubmissionID == nil)
        #expect(hike.pendingCommunityPhotoQueueing == nil)
    }

    // MARK: Which kind is unfinished

    /// A hike can owe both at once. The route goes first, because its review is
    /// what creates the listing that photographs are added to.
    @Test("the route is finished before the photographs when both are owed")
    func routeIsFinishedFirst() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        #expect(CommunityUploadKind.unfinished(of: hike) == nil)

        hike.unqueuedPhotoSubmissionID = "photo-submission-7"
        #expect(CommunityUploadKind.unfinished(of: hike) == .photos)

        hike.unqueuedSubmissionID = "submission-7"
        #expect(CommunityUploadKind.unfinished(of: hike) == .route)
    }

    // MARK: Withdrawing

    /// Left behind, the marker would have the share button offer to finish an
    /// upload this hike no longer has.
    @Test("forgetting a publication forgets what was owed for it")
    func forgettingThePublicationClearsTheMarker() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-7"
        hike.communityListingID = "listing-7"
        hike.unqueuedSubmissionID = "submission-7"

        let forgotten = CommunityPublicationCheck.forgetPublication(hike, submissionID: "submission-7")

        #expect(forgotten)
        #expect(hike.communitySubmissionID == nil)
        #expect(hike.communityListingID == nil)
        #expect(hike.unqueuedSubmissionID == nil)
    }

    /// The marker is cleared beside the columns before the save is tried. Not
    /// put back with them, it would be lost for good with the next unrelated
    /// save.
    @Test("a refused reset puts the marker back with the columns")
    func refusedForgetKeepsTheMarker() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-7"
        hike.communityListingID = "listing-7"
        hike.unqueuedSubmissionID = "submission-7"

        let forgotten = CommunityPublicationCheck.forgetPublication(
            hike,
            submissionID: "submission-7",
            save: { _ in throw CocoaError(.fileWriteNoPermission) }
        )

        #expect(!forgotten)
        #expect(hike.communitySubmissionID == "submission-7")
        #expect(hike.unqueuedSubmissionID == "submission-7")
    }
}
