//
//  CommunityImportedPhotoGuardTests.swift
//  OpenHikesTests
//
//  The photographs a hiker must never publish: somebody else's, in their
//  library because they saved the hike they came with.
//
//  ``CommunityImport`` copies a listing's photographs into the saved hike, and
//  ``CommunityPublishingEligibility`` offers that hike's photographs to the
//  same listing. ``HikePhoto/importedFromListingID`` is all that keeps the
//  author's own pictures from going back up under the importer's name.
//
//  Asserted on the publisher and not on the form, because
//  ``CommunityPublisher/ownPhotos(of:)`` is the one gate that the strip and the
//  upload both go through.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community imported photo guard")
struct CommunityImportedPhotoGuardTests {
    private static let target = CommunityPhotoTarget(
        listingID: "listing-1",
        title: "Almbachklamm",
        authorName: "Anna"
    )
    private static let imported = HikePhoto.Origin(importedFromListingID: "listing-1")

    @Test("a saved hike with only the author's photographs has nothing to contribute")
    func importedPhotographsAreNotAContribution() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(3), to: hike, origin: Self.imported)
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
        #expect(hike.communityPhotoSubmissionID == nil)
    }

    @Test("a saved hike the hiker photographed sends only their own pictures")
    func ownPhotographsGoAndImportedOnesDoNot() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike, origin: Self.imported)
        let mine = await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(3, after: 10_000), to: hike)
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
        #expect(draft.photoFileURLs.count == 3)
        // By the minute they were taken: the upload carries pins and not rows.
        #expect(draft.photoPins.map(\.capturedAt).sorted() == mine.map(\.capturedAt).sorted())
    }

    @Test("the form and the upload are offered the same photographs")
    func theStripAndTheUploadAgree() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike, origin: Self.imported)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(1, after: 10_000), to: hike)

        #expect(hike.photos.count == 3)
        #expect(CommunityPublisher.ownPhotos(of: hike).count == 1)
        #expect(CommunityPublisher.shareablePhotos(of: hike).count == 1)
        #expect(await CommunityPublisher.sendablePhotos(of: hike, store: sandbox.store).count == 1)
        #expect(CommunityPublisher.shareablePhotos(of: hike).first?.isOwn == true)
    }

    /// The hiker's own, but with no picture behind it to upload.
    @Test("a row read out of a GPX waypoint is not offered for publishing")
    func aPlaceOnlyRowIsNotOffered() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(1), to: hike)
        hike.photos.append(HikePhoto(isPlaceOnly: true))

        #expect(hike.photos.count == 2)
        // So the gate cannot ask `isOwn` alone.
        let everyRowIsTheHikersOwn = hike.photos.allSatisfy(\.isOwn)
        #expect(everyRowIsTheHikersOwn)
        #expect(CommunityPublisher.ownPhotos(of: hike).count == 1)
        #expect(CommunityPublisher.shareablePhotos(of: hike).count == 1)
        #expect(CommunityPublisher.shareablePhotos(of: hike).first?.recordsPlaceOnly == false)
    }

    /// A stored photograph without the field reads as the hiker's own, or every
    /// picture they already had would be hidden.
    @Test("a photograph with no provenance is the hiker's own")
    func absentProvenanceMeansOwn() {
        let photo = HikePhoto(capturedAt: .now)

        #expect(photo.importedFromListingID == nil)
        #expect(photo.isOwn)
    }
}
