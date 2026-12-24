//
//  CommunityPhotoPublisherTests.swift
//  OpenHikesTests
//
//  What leaves the device when a hiker adds photographs to a trail that is
//  already listed, and what is written down afterwards. **Nothing is recorded
//  until CloudKit has accepted it**, or a hiker would be told that pictures
//  which never left are waiting for review.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community photo publisher")
struct CommunityPhotoPublisherTests {
    private static let target = CommunityPhotoTarget(
        listingID: "listing-1",
        title: "Almbachklamm",
        authorName: "Anna"
    )

    @Test("the photographs and the target go up, and nothing else does")
    func draftCarriesThePhotographs() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context, title: "My walk up the gorge")
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(3), to: hike)
        let transport = StubCommunityTransport()

        let outcome = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: transport,
            store: sandbox.store
        )

        #expect(outcome == .submitted)
        let draft = try #require(transport.recording.photoDrafts.first)
        #expect(draft.target.listingID == "listing-1")
        #expect(draft.authorName == "Bern")
        #expect(draft.photoFileURLs.count == 3)
        // The two record fields describe each other by index.
        #expect(draft.photoPins.count == draft.photoFileURLs.count)
        #expect(draft.takenOn == hike.date)
        #expect(draft.hikeID == hike.id)
        #expect(transport.recording.submissions.isEmpty)
    }

    /// Where the reviewer's map stands (``CommunityPhotoReviewView``).
    @Test("the contribution is located at the first photograph that knows where it was")
    func draftStartsAtTheFirstAnchoredPhoto() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        // Apart, so that the first is not mistaken for the second.
        await sandbox.add(
            capturedAt: PhotoDiscoveryFixture.captureTimes(2),
            to: hike,
            at: { CLLocationCoordinate2D(latitude: 47.6 + Double($0) / 10_000, longitude: 12.8) }
        )
        let transport = StubCommunityTransport()

        _ = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "",
            transport: transport,
            store: sandbox.store
        )

        let draft = try #require(transport.recording.photoDrafts.first)
        let start = try #require(draft.startCoordinate)
        #expect(start.latitude == draft.photoPins.first?.latitude)
    }

    /// An empty submission would still be a record in a public database and a
    /// row in a reviewer's queue.
    @Test("a hike with no photographs sends nothing")
    func nothingToSend() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let transport = StubCommunityTransport()

        let outcome = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: transport
        )

        #expect(outcome == .refused(.noPhotosToShare))
        #expect(transport.recording.photoDrafts.isEmpty)
        #expect(hike.communityPhotoSubmissionID == nil)
    }

    /// Rows mirror between a hiker's devices and their files never do, so the
    /// files are asked and not the rows.
    @Test("a strip whose pixels are on another device sends nothing")
    func photosOnAnotherDeviceSendNothing() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        for _ in 0..<4 {
            hike.photos.append(HikePhoto())
        }
        let transport = StubCommunityTransport()

        let outcome = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: transport,
            store: sandbox.store
        )

        #expect(outcome == .refused(.noPhotosToShare))
        #expect(transport.recording.photoDrafts.isEmpty)
    }

    @Test("a refused upload writes nothing down")
    func failedContributionRecordsNothing() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = StubCommunityTransport()
        transport.submissionResult = .failure(.unreachable)

        let outcome = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: transport,
            store: sandbox.store
        )

        #expect(outcome == .refused(.unreachable))
        #expect(hike.communityPhotoSubmissionID == nil)
        #expect(hike.communityPhotoContributionID == nil)
    }

    @Test("an accepted upload is remembered on the hike")
    func acceptedContributionIsRecorded() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = StubCommunityTransport()
        transport.submissionResult = .success("photo-submission-42")

        _ = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: transport,
            store: sandbox.store
        )

        #expect(hike.communityPhotoSubmissionID == "photo-submission-42")
        // Photographs on somebody else's trail say nothing about whether this
        // walk was ever shared.
        #expect(hike.communitySubmissionID == nil)
        #expect(hike.communityListingID == nil)
    }

    /// The photographs are in the public database, and a refusal here would
    /// have the hiker send them again.
    @Test("a refused local commit is still a successful contribution")
    func refusedCommitStillContributed() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = StubCommunityTransport()
        transport.submissionResult = .success("photo-submission-42")

        let outcome = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: transport,
            store: sandbox.store,
            // The one before the upload goes through.
            save: { _ in
                if !transport.recording.photoDrafts.isEmpty { throw CocoaError(.fileWriteNoPermission) }
            }
        )

        #expect(outcome == .submitted)
        #expect(hike.communityPhotoSubmissionID == "photo-submission-42")
    }

    /// Left standing, the first answer would report a contribution nobody has
    /// reviewed as live, and the check skips a hike that has one.
    @Test("a second send clears the answer about the first")
    func secondSendClearsTheStaleAnswer() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        hike.communityPhotoSubmissionID = "photo-submission-1"
        hike.communityPhotoContributionID = "contribution-1"
        let transport = StubCommunityTransport()
        transport.submissionResult = .success("photo-submission-2")

        _ = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: transport,
            store: sandbox.store
        )

        #expect(hike.communityPhotoSubmissionID == "photo-submission-2")
        #expect(hike.communityPhotoContributionID == nil)
    }

    @Test("a struck-off photograph does not go")
    func exclusionIsHonored() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(3), to: hike)
        let excluded = try #require(hike.orderedPhotos.first)
        let transport = StubCommunityTransport()

        _ = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: transport,
            excludingPhotos: [excluded.id],
            store: sandbox.store
        )

        let draft = try #require(transport.recording.photoDrafts.first)
        #expect(draft.photoFileURLs.count == 2)
        #expect(draft.photoPins.count == 2)
        #expect(!draft.photoPins.contains { $0.capturedAt == excluded.capturedAt })
    }

    /// A kill in mid-upload is how a long send in the background usually ends,
    /// and only the sweep removes what it left (``CommunityStaging``).
    @Test("everything staged lands inside the directory the sweep owns")
    func stagingStaysInsideTheSweptDirectory() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = StubCommunityTransport()

        _ = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "",
            transport: transport,
            store: sandbox.store
        )

        let draft = try #require(transport.recording.photoDrafts.first)
        let parent = CommunityStaging.directory.standardizedFileURL.path
        #expect(draft.stagingDirectory.standardizedFileURL.path.hasPrefix(parent))
        #expect(draft.stagingDirectory.lastPathComponent.hasPrefix("CommunityPhotos-"))
        for url in draft.photoFileURLs {
            #expect(url.standardizedFileURL.path.hasPrefix(parent))
        }
    }
}
