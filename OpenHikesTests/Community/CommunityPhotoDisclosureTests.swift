//
//  CommunityPhotoDisclosureTests.swift
//  OpenHikesTests
//
//  The sentence under *What gets added*, held against what a contribution
//  carries. The promise and the payload are in different files.
//  ``CommunityShareDisclosureTests`` does the same for a shared hike.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community photo disclosure")
struct CommunityPhotoDisclosureTests {
    private static let trail = "Almbachklamm"

    /// Every field a contribution may have. One added to
    /// ``CommunityPhotoDraft`` fails here until it is disclosed, or is said
    /// below not to need it.
    private static let disclosedFields = Set([
        // In the sentence: the photographs, their places and times, and the
        // trail.
        "photoFileURLs",
        "photoPins",
        "target",
        // Not in the sentence: the form's own *Shared as* row, where a hiker
        // types it.
        "authorName",
        // The date on the reviewer's row, the day every pin already carries.
        "takenOn",
        // The record's own random name, which says nothing about the hiker.
        "submissionID",
        // Neither leaves the device. The hike id names the staging directory,
        // which is deleted on every exit.
        "hikeID",
        "stagingDirectory",
    ])

    @Test("every field a contribution carries is one the sentence accounts for")
    func nothingUndisclosed() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context, title: "My walk")
        hike.trackDescription = "Wet rock after rain."
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = StubCommunityTransport()

        _ = await CommunityPhotoPublisher.contribute(
            hike,
            to: CommunityPhotoTarget(
                listingID: "listing-1",
                title: Self.trail,
                authorName: "Anna"
            ),
            authorName: "Bern",
            transport: transport,
            store: sandbox.store
        )

        let draft = try #require(transport.recording.photoDrafts.first)
        let carried = Set(Mirror(reflecting: draft).children.compactMap(\.label))
        #expect(
            carried.subtracting(Self.disclosedFields).isEmpty,
            """
            CommunityPhotoDraft carries \(carried.subtracting(Self.disclosedFields)), \
            which the disclosure does not account for
            """
        )
        // A field the draft no longer has would be an exemption for nothing.
        #expect(Self.disclosedFields.subtracting(carried).isEmpty)
    }

    /// A shared hike sends all three, so a hiker who has read that form would
    /// expect them to go here too.
    @Test("the route, the notes and the name are promised to stay")
    func theWalkStaysBehind() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context, title: "My walk")
        hike.trackDescription = "Wet rock after rain."
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(2), to: hike)
        let transport = StubCommunityTransport()

        _ = await CommunityPhotoPublisher.contribute(
            hike,
            to: CommunityPhotoTarget(listingID: "listing-1", title: Self.trail, authorName: nil),
            authorName: "",
            transport: transport,
            store: sandbox.store
        )

        let draft = try #require(transport.recording.photoDrafts.first)
        let text = CommunityPhotoDisclosure.text(photoCount: 2, trailTitle: Self.trail)
        #expect(text.contains("stay on your device"))
        // It holds because the draft has no field for them, and not by the
        // wording.
        let carried = Set(Mirror(reflecting: draft).children.compactMap(\.label))
        #expect(!carried.contains("route"))
        #expect(!carried.contains("trackDescription"))
        #expect(!carried.contains("title"))
    }

    @Test("one photograph is not \"1 photos\"")
    func oneReadsAsEnglish() {
        let one = CommunityPhotoDisclosure.text(photoCount: 1, trailTitle: Self.trail)
        #expect(one.contains("One photo"))
        #expect(!one.contains("1 photo"))

        let several = CommunityPhotoDisclosure.text(photoCount: 4, trailTitle: Self.trail)
        #expect(several.contains("4 photos"))
    }

    /// The risk of this screen is a hiker sending pictures to a trail they did
    /// not mean.
    @Test("the trail is named whether or not anything is going")
    func theTrailIsAlwaysNamed() {
        #expect(CommunityPhotoDisclosure.text(photoCount: 0, trailTitle: Self.trail)
            .contains(Self.trail))
        #expect(CommunityPhotoDisclosure.text(photoCount: 3, trailTitle: Self.trail)
            .contains(Self.trail))
    }

    @Test("no photographs promises none")
    func nonePromisesNothing() {
        let text = CommunityPhotoDisclosure.text(photoCount: 0, trailTitle: Self.trail)
        #expect(text.contains("Nothing yet"))
        #expect(!text.contains("goes on"))
    }
}
