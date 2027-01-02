//
//  CommunityShareDisclosureTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// The sentence under *What gets shared*, held against the draft a share
/// uploads, because the promise and the payload are in different files.
@MainActor
@Suite("Community share disclosure")
struct CommunityShareDisclosureTests {
    private static func disclosure(for draft: CommunitySubmissionDraft) -> String {
        CommunityShareDisclosure.text(
            hasNotes: CommunityShareDisclosure.notes(from: draft.trackDescription) != nil,
            photoCount: draft.photoFileURLs.count
        )
    }

    private static func draft(
        describedAs description: String? = nil
    ) async throws -> CommunitySubmissionDraft {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.trackDescription = description }
        let transport = StubCommunityTransport()
        _ = await CommunityPublisher.share(
            hike,
            authorName: "Anna",
            transport: transport
        )
        return try #require(transport.recording.submissions.first)
    }

    /// A GPX file's description can be personal notes the hiker has not seen
    /// since the import, and it is published under their name.
    @Test("a description that is uploaded is disclosed")
    func uploadedDescriptionIsDisclosed() async throws {
        let draft = try await Self.draft(describedAs: "Parked at the end of my road")

        #expect(draft.trackDescription == "Parked at the end of my road")
        #expect(Self.disclosure(for: draft).contains("notes"))
    }

    @Test("a hike with no description promises no notes")
    func absentDescriptionIsNotClaimed() async throws {
        let draft = try await Self.draft()

        #expect(draft.trackDescription == nil)
        #expect(!Self.disclosure(for: draft).contains("notes"))
    }

    @Test("a blank description is neither shown nor promised")
    func blankDescriptionIsNotNotes() {
        #expect(CommunityShareDisclosure.notes(from: "   \n ") == nil)
        #expect(CommunityShareDisclosure.notes(from: "  Steep after the gate ") == "Steep after the gate")
    }

    /// The walk's pace goes up with its line, and "your route" alone reads as a
    /// shape on a map.
    @Test("the timing carried by the route is disclosed")
    func routeTimingIsDisclosed() async throws {
        let draft = try await Self.draft()

        #expect(draft.route.contains { $0.timestamp != nil })
        #expect(Self.disclosure(for: draft).contains("the time you reached it"))
        #expect(Self.disclosure(for: draft).contains("the date you hiked it"))
    }

    /// Every field of a point of the route, which goes up point by point: a new
    /// one is disclosed, or taken off in ``CommunityPublisher`` as `motion` is.
    @Test("a point of the route carries nothing the sentence leaves out")
    func motionStaysOnTheDevice() async throws {
        let sent: Set<String> = ["latitude", "longitude", "elevation", "timestamp", "provenance", "boundary"]
        var route = Fixture.ridgeRoute
        for index in route.indices.prefix(5) { route[index].motion = .nonPedestrian }
        route[3].provenance = .inferred
        route[4].boundary = .paused
        let transport = StubCommunityTransport()
        let context = try Fixture.modelContext()
        _ = await CommunityPublisher.share(
            // The pause takes the route's own length below what can be shared.
            Fixture.hike(in: context, route: route) { $0.distanceMeters = 5000 },
            authorName: "Anna",
            transport: transport
        )

        let uploaded = try #require(transport.recording.submissions.first).route
        #expect(uploaded.allSatisfy { $0.motion == nil })
        for index in route.indices { route[index].motion = nil }
        #expect(uploaded == route, "and the rest of each point goes as it was")
        #expect(Set(Mirror(reflecting: route[0]).children.compactMap(\.label)) == sent.union(["motion"]))
    }

    /// The claim the rest of this suite checks.
    @Test("every wording closes the list")
    func everyWordingClosesTheList() {
        for hasNotes in [true, false] {
            for photoCount in [0, 1, 5] {
                let text = CommunityShareDisclosure.text(
                    hasNotes: hasNotes,
                    photoCount: photoCount
                )
                #expect(text.hasSuffix("Nothing else from this hike."))
            }
        }
    }

    @Test("photographs are counted and their stripping is stated")
    func photoWordingCountsAndReassures() {
        let one = CommunityShareDisclosure.text(hasNotes: false, photoCount: 1)
        #expect(one.contains("One photo goes with it"))
        #expect(one.contains("original location data"))

        let several = CommunityShareDisclosure.text(hasNotes: false, photoCount: 4)
        #expect(several.contains("4 photos go with it"))

        #expect(!CommunityShareDisclosure.text(hasNotes: false, photoCount: 0).contains("photo"))
    }

    /// The draft of a hike whose photographs are really on this device, because
    /// an upload leaves the others out.
    private static func draftWithPhotos(
        _ count: Int,
        in sandbox: PhotoStoreSandbox
    ) async throws -> CommunitySubmissionDraft {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(count), to: hike)
        let transport = StubCommunityTransport()
        _ = await CommunityPublisher.share(
            hike,
            authorName: "Anna",
            transport: transport,
            store: sandbox.store
        )
        return try #require(transport.recording.submissions.first)
    }

    @Test("the time carried by a photo's pin is disclosed")
    func photoTimingIsDisclosed() async throws {
        let sandbox = PhotoStoreSandbox()
        let draft = try await Self.draftWithPhotos(2, in: sandbox)

        #expect(draft.photoPins.count == 2, "the pins this sentence is about")
        #expect(
            Set(draft.photoPins.map(\.capturedAt)).count == 2,
            "a distinct moment per photograph, which is what makes it worth disclosing"
        )
        let disclosure = Self.disclosure(for: draft)
        #expect(disclosure.contains("the spot on the trail and the time it was taken at"))
    }

    /// The catalog has one photograph's wording apart from the others'.
    @Test("one photograph's time is disclosed in its own wording")
    func singlePhotoTimingIsDisclosed() async throws {
        let sandbox = PhotoStoreSandbox()
        let draft = try await Self.draftWithPhotos(1, in: sandbox)

        #expect(draft.photoPins.count == 1)
        let disclosure = Self.disclosure(for: draft)
        #expect(disclosure.contains("One photo goes with it"))
        #expect(disclosure.contains("the spot on the trail and the time it was taken at"))
    }
}
