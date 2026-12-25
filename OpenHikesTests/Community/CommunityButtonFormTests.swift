//
//  CommunityButtonFormTests.swift
//  OpenHikesTests
//
//  Which form finishes sending photographs, for each trail they can have been
//  sent to.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community button form")
struct CommunityButtonFormTests {
    private static let savedTrail = CommunityPhotoTarget(listingID: "listing-9", title: "Königssee", authorName: "Anna")

    private let context: ModelContext

    init() throws {
        context = try Fixture.modelContext()
    }

    @Test("photographs sent to a saved trail are finished in the form about that trail")
    func aSavedTrail() {
        let hike = Fixture.hike(in: context) { $0.communityListingID = "listing-1" }

        let form = CommunityButtonForm.finishingPhotos(of: hike, to: Self.savedTrail)

        #expect(form == .photos(Self.savedTrail))
    }

    @Test("photographs sent to the hiker's own listing are finished in the form about it")
    func anOwnListing() throws {
        let hike = Fixture.hike(in: context) { $0.communityListingID = "listing-1" }
        let own = try #require(CommunityPhotoTarget.published(listingID: "listing-1", title: hike.displayTitle))

        #expect(CommunityButtonForm.finishingPhotos(of: hike, to: nil) == .photos(own))
    }

    @Test("a retread's trail is looked up, and found by the hike it retraces")
    func aRetread() async throws {
        let published = Fixture.hike(in: context, title: "Almbachklamm") { hike in
            hike.communitySubmissionID = "submission-1"
            hike.communityListingID = "listing-1"
        }
        let again = Fixture.hike(in: context, title: "Almbachklamm again", route: published.route)
        try context.save()
        let own = try #require(CommunityPhotoTarget.published(listingID: "listing-1", title: "Almbachklamm"))

        #expect(CommunityButtonForm.finishingPhotos(of: again, to: nil) == nil)
        #expect(await CommunityButtonForm.finishingPhotos(ofRetread: again, in: context) == .photos(own))
    }

    @Test("with no trail to be found the share form is up, which says why")
    func noTrailToBeFound() async throws {
        let hike = Fixture.hike(in: context)
        try context.save()

        #expect(await CommunityButtonForm.finishingPhotos(ofRetread: hike, in: context) == .share)
    }
}
