//
//  SheetCommunityLifetimeTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

/// A pushed-over screen and a popped one are indistinguishable from inside a
/// SwiftUI view, so a preview that disposed of itself on its own would delete,
/// under a second preview pushed from a map pin, photographs its detail still
/// points at. The hike would be imported without them, and trying again through
/// `CommunityImport.copyPhotos` would find no files to read.
@Suite("Sheet community lifetime")
struct SheetCommunityLifetimeTests {
    private static let listing = CommunityListing.stub(id: "pilis")
    private static let other = CommunityListing.stub(id: "ridge", submissionID: "submission-2")

    @Test("a preview pushed over is still on the stack")
    func aPreviewPushedOverIsRetained() {
        let presentation = SheetPresentation()
        presentation.path = [.communityHike(Self.listing)]
        presentation.path.append(.communityHike(Self.other))

        #expect(
            presentation.isPresentingCommunityHike(Self.listing),
            "the hiker is one Back from this screen, with its answer intact"
        )
        #expect(presentation.isPresentingCommunityHike(Self.other))
    }

    /// Back is the case that must still dispose: the screen is gone, its
    /// downloads are nobody's, and the map's line goes with it.
    @Test("a preview popped is not")
    func aPoppedPreviewIsReleased() {
        let presentation = SheetPresentation()
        presentation.path = [.communityHike(Self.listing), .communityHike(Self.other)]
        presentation.path.removeLast()
        #expect(presentation.isPresentingCommunityHike(Self.listing))

        presentation.path.removeLast()

        #expect(!presentation.isPresentingCommunityHike(Self.listing))
        #expect(!presentation.isPresentingCommunityHike(Self.other))
    }

    /// And a path replaced wholesale — what importing does, and what blocking
    /// does — releases everything on it.
    @Test("a path replaced releases the preview it replaced")
    func aReplacedPathReleasesThePreview() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let presentation = SheetPresentation()
        presentation.path = [.communityHike(Self.listing)]

        presentation.path = [.hike(hike)]

        #expect(!presentation.isPresentingCommunityHike(Self.listing))
    }
}
