//
//  CommunityContributedGalleryTests.swift
//  OpenHikesTests
//
//  How the photographs are numbered when a hike's own and the contributed ones
//  are one strip. The gallery's pages and the strip's identifiers go by
//  ``CommunityGalleryPhoto/index``, and a map pin of the same picture has the
//  same number.
//
//  The submission's own arrays hold none of the contributed ones.
//  ``CommunityHikeDetail/keptPhotos(at:)`` rewrites the record from them, and a
//  reviewer must never reach a picture somebody else owns.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@Suite("Community contributed gallery")
struct CommunityContributedGalleryTests {
    private static let hikeDate = Date(timeIntervalSince1970: 1_700_000_000)

    private static func pin(_ index: Int, anchored: Bool = true) -> CommunityPhotoPin {
        CommunityPhotoPin(
            capturedAt: hikeDate.addingTimeInterval(Double(index) * 60),
            coordinate: anchored
                ? CLLocationCoordinate2D(latitude: 47.6 + Double(index) / 1000, longitude: 12.8)
                : nil
        )
    }

    private static func url(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/\(name).jpeg")
    }

    private static func detail(
        own: Int,
        contributions: [CommunityPhotoContribution] = []
    ) -> CommunityHikeDetail {
        CommunityHikeDetail(
            listing: .stub(),
            route: [],
            trackDescription: nil,
            photoPins: (0..<own).map { pin($0) },
            photoFileURLs: (0..<own).map { url("own-\($0)") },
            photosOnRecord: own,
            contributions: contributions
        )
    }

    private static func contribution(
        id: String,
        author: String,
        count: Int,
        authorID: String = "author-1",
        anchored: Bool = true
    ) -> CommunityPhotoContribution {
        CommunityPhotoContribution(
            id: id,
            photoSubmissionID: "\(id)-submission",
            authorName: author,
            authorID: authorID,
            publishedAt: hikeDate,
            photoPins: (0..<count).map { pin($0, anchored: anchored) },
            photoFileURLs: (0..<count).map { url("\(id)-\($0)") },
            photosOnRecord: count
        )
    }

    @Test("a hike with no contributions draws exactly its own photographs")
    func noContributionsChangesNothing() {
        let detail = Self.detail(own: 3)

        #expect(detail.galleryPhotos.count == 3)
        #expect(detail.galleryPhotos.map(\.index) == [0, 1, 2])
        #expect(detail.galleryPhotos.allSatisfy { $0.contribution == nil })
        #expect(detail.galleryPhotos.allSatisfy { $0.credit == nil })
        #expect(detail.galleryPhotos == detail.ownGalleryPhotos)
    }

    /// The author's come first, then each set in publication order.
    @Test("contributed photographs are numbered on from the author's")
    func indexesRunOnAcrossSets() {
        let detail = Self.detail(
            own: 2,
            contributions: [
                Self.contribution(id: "c1", author: "Anna", count: 3),
                Self.contribution(id: "c2", author: "Bern", count: 1, authorID: "author-2"),
            ]
        )

        let gallery = detail.galleryPhotos
        #expect(gallery.map(\.index) == [0, 1, 2, 3, 4, 5])
        // Whose is whose, which the count alone would not show.
        #expect(gallery.map(\.credit) == [nil, nil, "Anna", "Anna", "Anna", "Bern"])
        #expect(gallery[2].fileURL == Self.url("c1-0"))
        #expect(gallery[5].fileURL == Self.url("c2-0"))
    }

    /// A curated OpenStreetMap trail is always this case.
    @Test("a hike with no photographs of its own starts at the contributions")
    func aTrailWithNoPicturesOfItsOwn() {
        let detail = Self.detail(
            own: 0,
            contributions: [Self.contribution(id: "c1", author: "Anna", count: 2)]
        )

        #expect(detail.galleryPhotos.map(\.index) == [0, 1])
        #expect(detail.galleryPhotos.map(\.credit) == ["Anna", "Anna"])
    }

    @Test("a contributed pin names the page the strip would open")
    func pinsAndPagesAgree() {
        let detail = Self.detail(
            own: 1,
            contributions: [Self.contribution(id: "c1", author: "Anna", count: 2)]
        )

        let gallery = detail.galleryPhotos
        for preview in detail.previewPhotos {
            let page = gallery.first { $0.index == preview.index }
            #expect(page?.fileURL == preview.fileURL, "pin \(preview.index) names another picture")
        }
        #expect(detail.previewPhotos.map(\.index) == [0, 1, 2])
    }

    /// As with a hike's own pictures, but set by set: an unanchored picture
    /// must not renumber the ones after it.
    @Test("an unanchored contributed photograph keeps its page and loses its pin")
    func unanchoredContributionsKeepTheirPage() {
        let detail = Self.detail(
            own: 1,
            contributions: [
                Self.contribution(id: "c1", author: "Anna", count: 2, anchored: false),
                Self.contribution(id: "c2", author: "Bern", count: 1, authorID: "author-2"),
            ]
        )

        #expect(detail.galleryPhotos.map(\.index) == [0, 1, 2, 3])
        // 3 and not 1: the last one keeps its number.
        #expect(detail.previewPhotos.map(\.index) == [0, 3])
    }

    /// Each set is a record of its own, and is judged on its own.
    @Test("an inconsistent set loses its pins and nobody else's")
    func oneBadSetCostsOnlyItsOwnPins() {
        var broken = Self.contribution(id: "c1", author: "Anna", count: 2)
        broken.photoPins = [Self.pin(0)]
        let detail = Self.detail(
            own: 1,
            contributions: [
                broken,
                Self.contribution(id: "c2", author: "Bern", count: 1, authorID: "author-2"),
            ]
        )

        #expect(!broken.isConsistent)
        // The gallery drops nothing, because a missing page would shift every
        // one after it.
        #expect(detail.galleryPhotos.map(\.index) == [0, 1, 2, 3])
        // Only the broken set says nothing about where its pictures were taken.
        #expect(detail.previewPhotos.map(\.index) == [0, 3])
    }

    @Test("contributions never reach what a reviewer would rewrite")
    func contributionsAreOutOfAReviewersReach() {
        let detail = Self.detail(
            own: 2,
            contributions: [Self.contribution(id: "c1", author: "Anna", count: 3)]
        )

        #expect(detail.photoFileURLs.count == 2)
        #expect(detail.photosOnRecord == 2)
        #expect(detail.hasEveryPhoto)
        // Every index the *merged* gallery offers, and still only the author's
        // pictures.
        let kept = detail.keptPhotos(at: Set(0..<detail.galleryPhotos.count))
        #expect(kept.count == 2)
        #expect(kept.map(\.fileURL) == [Self.url("own-0"), Self.url("own-1")])
        #expect(detail.ownGalleryPhotos.count == 2)
        #expect(detail.ownPreviewPhotos.count == 2)
    }

    /// What a report, a block and a takedown need, on every photograph.
    @Test("a contributed photograph carries both record names and its author")
    func attributionCarriesWhatTheMenuNeeds() throws {
        let detail = Self.detail(
            own: 0,
            contributions: [
                Self.contribution(id: "c1", author: "Anna", count: 1, authorID: "author-7"),
            ]
        )

        let attribution = try #require(detail.galleryPhotos.first?.contribution)
        #expect(attribution.contributionID == "c1")
        #expect(attribution.photoSubmissionID == "c1-submission")
        #expect(attribution.authorID == "author-7")
        #expect(attribution.credit == "Anna")
    }

    /// The credit is optional, so a block never goes by it.
    @Test("a contribution with no credit is still blockable")
    func anUncreditedContributionIsStillBlockable() throws {
        let detail = Self.detail(
            own: 0,
            contributions: [Self.contribution(id: "c1", author: "", count: 1, authorID: "author-7")]
        )

        let attribution = try #require(detail.galleryPhotos.first?.contribution)
        #expect(attribution.credit == nil)
        #expect(attribution.authorID == "author-7")
    }
}
