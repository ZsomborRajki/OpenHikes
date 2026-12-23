//
//  CommunitySharePhotoTallyTests.swift
//  OpenHikesTests
//
//  The number under the strip on both send forms, which has to be the number
//  that goes. The forms are SwiftUI bodies that only `OpenHikesUITests`
//  evaluates, so the arithmetic is held here.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community share photo tally")
struct CommunitySharePhotoTallyTests {
    /// Built from the strip's list, as both forms do.
    private func tally(
        of hike: Hike,
        excluding excluded: Set<UUID>,
        files: CommunityPhotoFiles
    ) -> CommunitySharePhotoTally {
        CommunitySharePhotoTally(
            offered: CommunityPublisher.shareablePhotos(of: hike),
            excluding: excluded,
            files: files
        )
    }

    /// A guess about rows, so the form holds its Send button until
    /// ``hasCounted``.
    @Test("with no answer from the disk, the rows are the estimate")
    func rowsAreTheEstimateUntilTheDiskAnswers() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        for _ in 0..<3 { hike.photos.append(HikePhoto()) }

        let tally = tally(of: hike, excluding: [], files: .unasked)

        #expect(tally.includedCount == 3)
        #expect(tally.count == 3)
        #expect(!tally.hasCounted)
        #expect(tally.hasSomethingToSend)
        #expect(tally.unsendableCount == 0)
    }

    @Test("the disk's answer replaces the estimate")
    func theDisksAnswerWins() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let photos = (0..<5).map { _ in HikePhoto() }
        for photo in photos { hike.photos.append(photo) }

        let tally = tally(
            of: hike,
            excluding: [],
            files: .answered([photos[0].id, photos[1].id])
        )

        #expect(tally.count == 2)
        #expect(tally.hasCounted)
        // The other three are on the device they were added on, and the form
        // says so.
        #expect(tally.unsendableCount == 3)
    }

    @Test("an excluded photograph is not counted")
    func exclusionsComeOffTheCount() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let photos = (0..<4).map { _ in HikePhoto() }
        for photo in photos { hike.photos.append(photo) }

        let tally = tally(
            of: hike,
            excluding: [photos[0].id, photos[1].id],
            files: .unasked
        )

        #expect(tally.includedCount == 2)
        #expect(tally.count == 2)
    }

    /// Applied before them, striking one off would send one fewer than the cap.
    @Test("the cap is applied after the exclusions, so striking one off lets another in")
    func theCapComesAfterTheExclusions() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let photos = (0..<(CommunityPublisher.maximumPhotos + 4)).map { _ in HikePhoto() }
        for photo in photos { hike.photos.append(photo) }

        let full = tally(of: hike, excluding: [], files: .unasked)
        #expect(full.includedCount == CommunityPublisher.maximumPhotos + 4)
        #expect(full.count == CommunityPublisher.maximumPhotos)

        // More than the cap are still ticked, so the next picture takes the
        // slot.
        let trimmed = tally(
            of: hike,
            excluding: [photos[0].id],
            files: .unasked
        )
        #expect(trimmed.count == CommunityPublisher.maximumPhotos)
    }

    /// A row with no file here takes no place under the cap.
    @Test("the cap is applied to the pictures with a file here")
    func theCapComesAfterTheFiles() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let elsewhere = (0..<4).map { _ in HikePhoto() }
        let here = (0..<CommunityPublisher.maximumPhotos + 2).map { _ in HikePhoto() }
        for photo in elsewhere + here { hike.photos.append(photo) }

        let tally = tally(of: hike, excluding: [], files: .answered(Set(here.map(\.id))))

        #expect(tally.count == CommunityPublisher.maximumPhotos)
        #expect(tally.unsendableCount == 4)
    }

    /// The strip does not draw a listing author's pictures, and the upload does
    /// not take them.
    @Test("somebody else's photographs are not this hiker's to send")
    func importedPhotographsAreNotCounted() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.photos.append(HikePhoto())
        hike.photos.append(HikePhoto(importedFromListingID: "listing-1"))
        // A `<wpt>` of an imported file: a place with no picture behind it.
        hike.photos.append(HikePhoto(isPlaceOnly: true))

        let tally = tally(of: hike, excluding: [], files: .unasked)

        #expect(tally.includedCount == 1)
    }

    /// The ordinary state of a trail somebody saved and has not photographed
    /// yet.
    @Test("a hike with nothing to send says so")
    func nothingToSend() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        let unasked = tally(of: hike, excluding: [], files: .unasked)
        #expect(!unasked.hasSomethingToSend)

        // Only the files can report this one: a row whose picture is on another
        // device.
        hike.photos.append(HikePhoto())
        let asked = tally(of: hike, excluding: [], files: .answered([]))
        #expect(!asked.hasSomethingToSend)
        #expect(asked.unsendableCount == 1)
    }

    /// Both forms count from the strip's list, so it has to be the hiker's own
    /// photographs reordered and nothing else. This hike has every kind of row
    /// the gate tells apart.
    @Test("the strip's list counts the same as the hiker's own photographs, on a mixed hike")
    func theStripsListCountsLikeTheOwnPhotos() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let spot = CLLocationCoordinate2D(latitude: 47.6, longitude: 12.8)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        // Later photographs first, with anchored ones in between, so that the
        // strip's order differs from the hike's.
        let unanchored = HikePhoto(capturedAt: start)
        let anchored = HikePhoto(capturedAt: start.addingTimeInterval(60), coordinate: spot)
        var sent = HikePhoto(capturedAt: start.addingTimeInterval(120))
        sent.sentToCommunityAt = start.addingTimeInterval(3600)
        let sentAnchored = {
            var photo = HikePhoto(capturedAt: start.addingTimeInterval(180), coordinate: spot)
            photo.sentToCommunityAt = start.addingTimeInterval(3600)
            return photo
        }()
        hike.photos = [
            sentAnchored,
            HikePhoto(importedFromListingID: "listing-1"),
            sent,
            HikePhoto(isPlaceOnly: true),
            anchored,
            unanchored,
        ]

        let own = CommunityPublisher.ownPhotos(of: hike)
        let offered = CommunityPublisher.shareablePhotos(of: hike)
        #expect(offered.map(\.id) != own.map(\.id), "precondition: the strip reorders")
        #expect(Set(offered.map(\.id)) == Set(own.map(\.id)))
        #expect(offered.count == own.count)

        let excluded: Set<UUID> = [sent.id, anchored.id]
        let fromStrip = CommunitySharePhotoTally(offered: offered, excluding: excluded, files: .unasked)
        let fromOwn = CommunitySharePhotoTally(offered: own, excluding: excluded, files: .unasked)
        #expect(fromStrip.includedCount == 2)
        #expect(fromStrip.includedCount == fromOwn.includedCount)
        #expect(fromStrip.count == fromOwn.count)
        #expect(fromStrip.hasSomethingToSend == fromOwn.hasSomethingToSend)

        // One of the two still ticked has its file here.
        let answered = CommunitySharePhotoTally(
            offered: offered,
            excluding: excluded,
            files: .answered([unanchored.id])
        )
        #expect(answered.count == 1)
        #expect(answered.unsendableCount == 1)

        // What the contribution form says is already up there, struck off.
        let alreadySent = { (photos: [HikePhoto]) in
            photos.count { $0.hasBeenSentToCommunity && excluded.contains($0.id) }
        }
        #expect(alreadySent(offered) == 1)
        #expect(alreadySent(offered) == alreadySent(own))
    }

    @Test("the sentence about the pictures staying behind reads for one and for many")
    func theSentenceIsNumberNeutral() {
        let one = CommunitySharePhotoTally.onAnotherDevice(count: 1)
        #expect(one.hasPrefix("One of this hike’s photos is"))
        #expect(!one.contains("1 of"))

        let many = CommunitySharePhotoTally.onAnotherDevice(count: 4)
        #expect(many.hasPrefix("4 of this hike’s photos are"))
    }
}
