//
//  CommunityOwnListingPhotosTests.swift
//  OpenHikesTests
//
//  Adding photographs to a hike this hiker has already published. A submission
//  cannot be amended (``CommunitySchema``), and sharing again would make a
//  second listing of the same walk. So they go on the listing that is there, as
//  a contribution.
//
//  A photograph that was uploaded must not go again: nothing replaces the first
//  copy, so a second is there beside it for good.
//  ``HikePhoto/sentToCommunityAt`` says which have gone. Both senders stamp it,
//  and only on the pictures whose files really left, because one marked in
//  error could never be sent.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Photographs onto a hike of your own")
struct CommunityOwnListingPhotosTests {
    // MARK: - Where they go

    @Test("a published hike is a target, and one the hiker owns")
    func aPublishedHikeIsItsOwnTarget() throws {
        let target = try #require(
            CommunityPhotoTarget.published(listingID: "listing-7", title: "Almbachklamm")
        )

        #expect(target.listingID == "listing-7")
        #expect(target.title == "Almbachklamm")
        #expect(target.isYours)
        // Naming the hiker back to themselves would read as a stranger on their
        // own trail.
        #expect(target.authorName == nil)
        #expect(!target.isCurated)
    }

    @Test("a hike that is not live is not a target at all")
    func anUnpublishedHikeIsNotATarget() {
        // `nil` for a hike never shared, waiting for review or declined.
        #expect(CommunityPhotoTarget.published(listingID: nil, title: "Almbachklamm") == nil)
    }

    @Test("a retread of your own hike is yours too")
    func aRetreadTargetIsYours() async throws {
        let context = try Fixture.modelContext()
        let published = Fixture.hike(in: context, title: "Almbachklamm") { hike in
            hike.communitySubmissionID = "submission-1"
            hike.communityListingID = "listing-1"
        }
        let again = Fixture.hike(in: context, title: "Almbachklamm again", route: published.route)
        try context.save()

        let eligibility = await CommunityPublishingCheck.eligibility(of: again, in: context)

        let target = try #require(eligibility?.photoTarget)
        #expect(target.listingID == "listing-1")
        #expect(target.isYours)
    }

    /// A published hike can have been cut below the length a new share starts
    /// at, and is no less published.
    @Test("the form about a hike's own listing says that it is published, however short it is now", arguments: [
        900.0, 5000,
    ])
    func anOwnListingIsPublishedAtAnyLength(meters: Double) throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { hike in
            hike.distanceMeters = meters
            hike.communityListingID = "listing-7"
        }
        let target = try #require(CommunityPhotoTarget.published(listingID: "listing-7", title: "Almbachklamm"))

        for isSpoken in [false, true] {
            let explanation = CommunityPhotoShareSheet.explanation(for: hike, target: target, isSpoken: isSpoken)
            #expect(explanation?.hasPrefix("You’ve already published this hike.") == true)
        }
    }

    @Test("the form about another listing still says why the walk stays")
    func aShortWalkForAnotherListingIsTooShort() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.distanceMeters = 900 }
        let target = try #require(CommunityPhotoTarget.published(listingID: "listing-7", title: "Almbachklamm"))

        let explanation = CommunityPhotoShareSheet.explanation(for: hike, target: target)

        #expect(explanation?.hasPrefix("Community hikes start at") == true)
    }

    // MARK: - Which of them go

    @Test("sharing a hike stamps the photographs that actually went")
    func sharingStampsWhatWent() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context, title: "Almbachklamm")
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        // Its file is on the device it was added on, so the upload leaves it
        // out, and marking it as sent would keep it from ever going from here.
        let elsewhere = HikePhoto(capturedAt: Date(timeIntervalSince1970: 1_700_000_500))
        hike.photos.append(elsewhere)

        let outcome = await CommunityPublisher.share(
            hike,
            authorName: "Ada",
            transport: StubCommunityTransport(),
            store: sandbox.store
        )

        #expect(outcome == .submitted)
        let stamped = hike.photos.filter(\.hasBeenSentToCommunity).map(\.id)
        #expect(stamped.count == 2)
        #expect(!stamped.contains(elsewhere.id))
    }

    @Test("what the form leaves out is what has already gone")
    func theFormOpensOnWhatHasNotGone() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context, title: "Almbachklamm")
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)

        _ = await CommunityPublisher.share(
            hike,
            authorName: "Ada",
            transport: StubCommunityTransport(),
            store: sandbox.store
        )
        // Added after the walk went live. Found by what is new and not by
        // position, because the helper gives every batch the same capture
        // times.
        let before = Set(hike.photos.map(\.id))
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(1), to: hike)
        let added = try #require(hike.photos.first { !before.contains($0.id) })

        let excluded = CommunityPublisher.alreadySentPhotoIDs(of: hike)

        #expect(excluded.count == 2)
        #expect(!excluded.contains(added.id))
        let sendable = await CommunityPublisher.sendablePhotos(
            of: hike,
            excluding: excluded,
            store: sandbox.store
        )
        #expect(sendable == [added])
    }

    @Test("a top-up carries the new photograph and not the published one")
    func aTopUpSendsOnlyWhatIsNew() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context, title: "Almbachklamm")
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = StubCommunityTransport()

        _ = await CommunityPublisher.share(
            hike,
            authorName: "Ada",
            transport: transport,
            store: sandbox.store
        )
        hike.communityListingID = "listing-1"
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(1), to: hike)

        let target = try #require(
            CommunityPhotoTarget.published(
                listingID: hike.communityListingID,
                title: hike.displayTitle
            )
        )
        let outcome = await CommunityPhotoPublisher.contribute(
            hike,
            to: target,
            authorName: "Ada",
            transport: transport,
            excludingPhotos: CommunityPublisher.alreadySentPhotoIDs(of: hike),
            store: sandbox.store
        )

        #expect(outcome == .submitted)
        let draft = try #require(transport.recording.photoDrafts.first)
        #expect(draft.photoFileURLs.count == 1)
        #expect(draft.target.listingID == "listing-1")
        #expect(transport.recording.submissions.count == 1)
        // A third visit to the form opens with nothing to send.
        #expect(CommunityPublisher.alreadySentPhotoIDs(of: hike).count == 3)
    }

    @Test("a contribution that never left stamps nothing")
    func afailedContributionStampsNothing() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context, title: "Almbachklamm")
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = StubCommunityTransport()
        transport.submissionResult = .failure(CommunityFailure.unreachable)

        let outcome = await CommunityPhotoPublisher.contribute(
            hike,
            to: CommunityPhotoTarget(listingID: "listing-1", title: "Almbachklamm"),
            authorName: "Ada",
            transport: transport,
            store: sandbox.store
        )

        #expect(outcome == .refused(.unreachable))
        // Written down before CloudKit has accepted them, these pictures could
        // never be sent again.
        #expect(CommunityPublisher.alreadySentPhotoIDs(of: hike).isEmpty)
    }

    @Test("a picture sent twice keeps the stamp it got the first time")
    func theFirstStampStands() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Almbachklamm")
        let first = HikePhoto(capturedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let second = HikePhoto(capturedAt: Date(timeIntervalSince1970: 1_700_000_060))
        hike.photos.append(contentsOf: [first, second])
        let sent = Date(timeIntervalSince1970: 1_700_001_000)
        let later = Date(timeIntervalSince1970: 1_700_009_000)

        CommunityPublisher.markSent([first.id], by: "set-1", as: .photos, on: hike, at: sent)
        CommunityPublisher.markSent([first.id, second.id], by: "set-2", as: .photos, on: hike, at: later)

        let stamps = Dictionary(
            uniqueKeysWithValues: hike.photos.map { ($0.id, $0.sentToCommunityAt) }
        )
        #expect(stamps[first.id] == sent)
        #expect(stamps[second.id] == later)
    }

    @Test("an id belonging to no row of this hike marks nothing")
    func aStrangerIDMarksNothing() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Almbachklamm")
        hike.photos.append(HikePhoto(capturedAt: Date(timeIntervalSince1970: 1_700_000_000)))

        CommunityPublisher.markSent([UUID()], by: "set-1", as: .photos, on: hike, at: .now)

        #expect(CommunityPublisher.alreadySentPhotoIDs(of: hike).isEmpty)
    }

    // MARK: - What the strip says about them

    @Test("a tile that has already gone says so, whichever way it is pointing")
    func theStripNamesWhatHasAlreadyGone() {
        var photo = HikePhoto(capturedAt: Date(timeIntervalSince1970: 1_700_000_000))
        photo.sentToCommunityAt = Date(timeIntervalSince1970: 1_700_001_000)

        let struckOff = CommunitySharePhotoStrip.label(for: photo, choice: .struckOff, among: 3)
        let putBack = CommunitySharePhotoStrip.label(for: photo, choice: .shared, among: 3)

        // A tile cannot draw this: struck off by the form because a copy is up
        // there, and not by the hiker.
        #expect(struckOff.contains("already sent"))
        #expect(putBack.contains("already sent"))
        let fresh = CommunitySharePhotoStrip.label(
            for: HikePhoto(capturedAt: Date(timeIntervalSince1970: 1_700_000_000)),
            choice: .struckOff,
            among: 3
        )
        #expect(!fresh.contains("already sent"))
    }
}
