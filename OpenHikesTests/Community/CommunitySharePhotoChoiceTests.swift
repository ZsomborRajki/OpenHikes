//
//  CommunitySharePhotoChoiceTests.swift
//  OpenHikesTests
//
//  Which photographs a share carries once the hiker has struck some off. The
//  exclusion has to come before the cap: after it, the first picture past the
//  cap would stay out and the walk would lose a slot.
//
//  A picture is recognized in the draft by the minute it was taken: the upload
//  carries pins and not rows, and a pin has no id.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community share photo choice")
struct CommunitySharePhotoChoiceTests {
    private static let firstCapture: TimeInterval = 1_700_000_000
    private static let captureGap: TimeInterval = 60

    private static func capturedAt(_ index: Int) -> Date {
        Date(timeIntervalSince1970: firstCapture + Double(index) * captureGap)
    }

    /// What the upload took.
    private func share(
        _ hike: Hike,
        excluding excluded: Set<UUID>,
        in sandbox: PhotoStoreSandbox
    ) async throws -> CommunitySubmissionDraft {
        let transport = StubCommunityTransport()
        let outcome = await CommunityPublisher.share(
            hike,
            authorName: "Anna",
            transport: transport,
            excludingPhotos: excluded,
            store: sandbox.store
        )
        #expect(outcome == .submitted)
        return try #require(transport.recording.submissions.first)
    }

    @Test("a photograph struck off the strip does not go")
    func anExcludedPhotographIsNotUploaded() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        let photos = await sandbox.add(capturedAt: (0..<3).map(Self.capturedAt), to: hike)

        let draft = try await share(hike, excluding: [photos[1].id], in: sandbox)

        #expect(draft.photoFileURLs.count == 2)
        #expect(draft.photoPins.count == 2)
        #expect(
            draft.photoPins.map(\.capturedAt) == [Self.capturedAt(0), Self.capturedAt(2)],
            "the two that were left ticked, in the order they were walked"
        )
    }

    @Test("striking one off lets the next one in, rather than sending one fewer")
    func exclusionIsAppliedBeforeTheCap() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        let overCap = CommunityPublisher.maximumPhotos + 1
        let photos = await sandbox.add(capturedAt: (0..<overCap).map(Self.capturedAt), to: hike)

        let draft = try await share(hike, excluding: [photos[0].id], in: sandbox)

        #expect(
            draft.photoFileURLs.count == CommunityPublisher.maximumPhotos,
            "a full submission, not one short"
        )
        let taken = Set(draft.photoPins.map(\.capturedAt))
        #expect(!taken.contains(Self.capturedAt(0)), "the one struck off stayed behind")
        #expect(
            taken.contains(Self.capturedAt(overCap - 1)),
            "and the one that had been over the cap came in"
        )
    }

    @Test("the number under the strip is the number that goes")
    func theFormsCountMatchesTheUpload() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        let photos = await sandbox.add(capturedAt: (0..<4).map(Self.capturedAt), to: hike)
        let excluded: Set<UUID> = [photos[0].id, photos[3].id]

        let offered = CommunityPublisher.shareablePhotos(of: hike)
        let onThisDevice = await CommunityPublisher.photosOnThisDevice(
            among: offered,
            store: sandbox.store
        )
        let formCount = CommunitySharePhotoTally(
            offered: offered,
            excluding: excluded,
            files: .answered(onThisDevice)
        ).count
        let draft = try await share(hike, excluding: excluded, in: sandbox)

        #expect(formCount == draft.photoFileURLs.count)
        #expect(formCount == 2)
    }

    @Test("striking every photograph off shares none of them")
    func excludingEverythingSendsNoPhotographs() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        let photos = await sandbox.add(capturedAt: (0..<3).map(Self.capturedAt), to: hike)

        let draft = try await share(hike, excluding: Set(photos.map(\.id)), in: sandbox)

        #expect(draft.photoFileURLs.isEmpty)
        #expect(draft.photoPins.isEmpty)
        // Striking off every picture is not a refusal to share the hike.
        #expect(!draft.route.isEmpty)
    }

    @Test("an untouched strip sends every photograph")
    func anUntouchedStripIsUnchanged() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: (0..<3).map(Self.capturedAt), to: hike)

        let draft = try await share(hike, excluding: [], in: sandbox)

        #expect(draft.photoFileURLs.count == 3)
    }

    /// The struck-off ones stay, to be put back. The order is the upload's, so
    /// that the ones that fit under the cap are drawn first.
    @Test("the strip offers every photograph, in the order the upload takes them")
    func theStripOffersEverythingInUploadOrder() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        let photos = await sandbox.add(capturedAt: (0..<3).map(Self.capturedAt), to: hike)

        let offered = CommunityPublisher.shareablePhotos(of: hike)

        #expect(offered.map(\.id) == photos.map(\.id))
        #expect(
            CommunityPublisher.shareablePhotos(of: hike).count == hike.photos.count,
            "a struck-off picture is still drawn, or there would be no way back"
        )
    }
}
