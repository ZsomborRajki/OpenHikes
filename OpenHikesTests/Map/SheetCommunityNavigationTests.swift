//
//  SheetCommunityNavigationTests.swift
//  OpenHikesTests
//
//  Who owns the sheet's navigation when a community import finishes. The import
//  outlives the screen that started it, or its photographs would be lost, but
//  its navigation must not: ``SheetPresentation/isShowingCommunityHike(_:)``.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Sheet community navigation")
struct SheetCommunityNavigationTests {
    private static let listing = CommunityListing.stub(id: "pilis")

    @Test("an open preview still owns the navigation")
    func anOpenPreviewOwnsTheNavigation() {
        let presentation = SheetPresentation()
        presentation.path = [.communityHike(Self.listing)]

        #expect(presentation.isShowingCommunityHike(Self.listing))
    }

    @Test("a preview backed out of does not")
    func aBackedOutPreviewDoesNot() {
        let presentation = SheetPresentation()
        presentation.path = [.communityHike(Self.listing)]
        presentation.path.removeAll()

        #expect(!presentation.isShowingCommunityHike(Self.listing))
    }

    /// Back, then another hike opened, while the first import is still copying
    /// photographs.
    @Test("a newer destination is not replaced by an older import")
    func aNewerDestinationIsNotReplaced() throws {
        let context = try Fixture.modelContext()
        let other = Fixture.hike(in: context, title: "Somewhere else")
        let presentation = SheetPresentation()
        presentation.path = [.communityHike(Self.listing)]
        presentation.path = [.hike(other)]

        #expect(!presentation.isShowingCommunityHike(Self.listing))
        #expect(presentation.path == [.hike(other)], "the newer navigation stands")
    }

    @Test("another hike's preview is not this one")
    func anotherPreviewIsNotThisOne() {
        let presentation = SheetPresentation()
        presentation.path = [.communityHike(.stub(id: "another", submissionID: "submission-2"))]

        #expect(!presentation.isShowingCommunityHike(Self.listing))
    }

    /// The import's navigation assigns the whole path, so it would take the
    /// pushed screen away too.
    @Test("a screen pushed over the preview takes ownership with it")
    func aPushedScreenTakesOwnership() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let presentation = SheetPresentation()
        presentation.path = [.communityHike(Self.listing), .hike(hike)]

        #expect(!presentation.isShowingCommunityHike(Self.listing))
    }
}
