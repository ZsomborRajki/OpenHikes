//
//  CommunityContributionVisibilityTests.swift
//  OpenHikesTests
//
//  What a trail's screen may still draw once a contributor was blocked, or a
//  set taken down, in the gallery open over it.
//
//  The request leaves blocked authors out before the download, and both
//  decisions are made after it. Closing the gallery fetches nothing again
//  (``CommunityHikeView/load()``), so without a filter on the draw their
//  pictures would stay in the strip behind it, and Guideline 1.2 wants a block
//  that works.
//
//  The whole detail is filtered and not the strip, because
//  ``CommunityHikeDetail/galleryPhotos`` and
//  ``CommunityHikeDetail/previewPhotos`` number the same pictures the same way.
//  Filtered in one alone, a map pin would open the page next to its own.
//
//  The open gallery is the one place that keeps a set taken down in it: see
//  ``CommunityPhotoViewer/Live``.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@Suite("Community contribution visibility")
struct CommunityContributionVisibilityTests {
    private static let hikeDate = Date(timeIntervalSince1970: 1_700_000_000)

    private static func pin(_ index: Int) -> CommunityPhotoPin {
        CommunityPhotoPin(
            capturedAt: hikeDate.addingTimeInterval(Double(index) * 60),
            coordinate: CLLocationCoordinate2D(
                latitude: 47.6 + Double(index) / 1000,
                longitude: 12.8
            )
        )
    }

    private static func url(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/\(name).jpeg")
    }

    private static func contribution(
        id: String,
        authorID: String,
        count: Int = 2
    ) -> CommunityPhotoContribution {
        CommunityPhotoContribution(
            id: id,
            photoSubmissionID: "\(id)-submission",
            authorName: "Author \(authorID)",
            authorID: authorID,
            publishedAt: hikeDate,
            photoPins: (0..<count).map { pin($0) },
            photoFileURLs: (0..<count).map { url("\(id)-\($0)") },
            photosOnRecord: count
        )
    }

    private static func detail(own: Int, _ sets: [CommunityPhotoContribution]) -> CommunityHikeDetail {
        CommunityHikeDetail(
            listing: .stub(),
            route: [],
            trackDescription: nil,
            photoPins: (0..<own).map { pin($0) },
            photoFileURLs: (0..<own).map { url("own-\($0)") },
            photosOnRecord: own,
            contributions: sets
        )
    }

    @Test("a hiker who has hidden nothing sees every set")
    func nothingHiddenChangesNothing() {
        let detail = Self.detail(own: 1, [
            Self.contribution(id: "c1", authorID: "author-1"),
            Self.contribution(id: "c2", authorID: "author-2"),
        ])

        let visible = detail.excluding(authors: [], contributions: [])

        #expect(visible.contributions.map(\.id) == ["c1", "c2"])
        #expect(visible.galleryPhotos == detail.galleryPhotos)
    }

    /// By the contributor, and not by the set that was on screen.
    @Test("blocking a contributor takes all of their sets off the trail")
    func blockingTakesEverySetFromThatContributor() {
        let detail = Self.detail(own: 0, [
            Self.contribution(id: "c1", authorID: "author-1"),
            Self.contribution(id: "c2", authorID: "author-2"),
            Self.contribution(id: "c3", authorID: "author-1"),
        ])

        let visible = detail.excluding(authors: ["author-1"], contributions: [])

        #expect(visible.contributions.map(\.id) == ["c2"])
    }

    @Test("a takedown removes that set and leaves the contributor's others")
    func takingOneDownLeavesTheRest() {
        let detail = Self.detail(own: 0, [
            Self.contribution(id: "c1", authorID: "author-1"),
            Self.contribution(id: "c2", authorID: "author-1"),
        ])

        let visible = detail.excluding(authors: [], contributions: ["c1"])

        #expect(visible.contributions.map(\.id) == ["c2"])
    }

    @Test("the gallery and the pins renumber together once a set is hidden")
    func indexesCloseUpBehindAHiddenSet() {
        let detail = Self.detail(own: 1, [
            Self.contribution(id: "c1", authorID: "author-1", count: 2),
            Self.contribution(id: "c2", authorID: "author-2", count: 2),
        ])

        let visible = detail.excluding(authors: ["author-1"], contributions: [])

        #expect(visible.galleryPhotos.map(\.index) == [0, 1, 2])
        #expect(visible.galleryPhotos.map(\.fileURL) == [
            Self.url("own-0"), Self.url("c2-0"), Self.url("c2-1"),
        ])
        // The map draws from the other list.
        #expect(visible.previewPhotos.map(\.index) == visible.galleryPhotos.map(\.index))
    }

    /// A reviewer rewrites the record from these arrays
    /// (`CommunityContributedGalleryTests`), and neither decision is about the
    /// hike's own author.
    @Test("the hike author's own photographs are never touched")
    func theSubmissionsOwnPhotographsSurvive() {
        let detail = Self.detail(own: 2, [Self.contribution(id: "c1", authorID: "author-1")])

        let visible = detail.excluding(authors: ["author-1"], contributions: ["c1"])

        #expect(visible.contributions.isEmpty)
        #expect(visible.photoFileURLs == detail.photoFileURLs)
        #expect(visible.photosOnRecord == detail.photosOnRecord)
        #expect(visible.ownGalleryPhotos == detail.ownGalleryPhotos)
        #expect(visible.galleryPhotos == detail.ownGalleryPhotos)
    }

    // MARK: - The gallery open over it

    /// A gallery opened now over `detail`, as `MapSheet.openGallery` opens it.
    private static func gallery(
        over detail: CommunityHikeDetail,
        review: CommunityReviewQueue,
        blockList: CommunityBlockList = .scratch()
    ) -> CommunityPhotoViewer.Live {
        let session = CommunityPreviewSession(listing: detail.listing)
        session.phase = .loaded(detail)
        return CommunityPhotoViewer.Live(session: session, blockList: blockList, review: review)
    }

    /// Its page has the menu that finishes the takedown, and the alert that
    /// says so. Alone, first and last, beside another contributor's.
    @Test(
        "photographs whose takedown half failed keep their pages in the open gallery",
        arguments: [["c1"], ["c1", "c2"], ["c2", "c1"]]
    )
    func aHalfFailedTakedownKeepsItsPages(sets: [String]) async throws {
        let detail = Self.detail(own: 0, sets.map { Self.contribution(id: $0, authorID: "author-\($0)") })
        let transport = StubCommunityTransport()
        transport.takeDownPhotosResult = .success(.unlisted(cleanupFailure: .unreachable))
        let review = CommunityReviewQueue(transport: transport)
        let gallery = Self.gallery(over: detail, review: review)
        let photos = try #require(
            gallery.photos(otherwise: []).compactMap(\.contribution).first { $0.contributionID == "c1" }
        )

        _ = try await review.takeDown(photos)

        #expect(gallery.photos(otherwise: []) == detail.galleryPhotos)
        #expect(review.takenDownContributions == ["c1"], "which the strip behind it leaves out")
    }

    @Test("photographs taken down before the gallery opened are not in it")
    func aGalleryOpenedAfterATakedownLeavesThemOut() async throws {
        let detail = Self.detail(own: 1, [
            Self.contribution(id: "c1", authorID: "author-1"),
            Self.contribution(id: "c2", authorID: "author-2"),
        ])
        let review = CommunityReviewQueue(transport: StubCommunityTransport())
        _ = try await review.takeDown(try #require(detail.contributions.first?.galleryAttribution))

        let gallery = Self.gallery(over: detail, review: review)

        #expect(gallery.photos(otherwise: []).map(\.fileURL) == [
            Self.url("own-0"), Self.url("c2-0"), Self.url("c2-1"),
        ])
    }

    @Test("a contributor blocked in the open gallery leaves it at once")
    func aBlockReachesTheOpenGallery() {
        let detail = Self.detail(own: 1, [Self.contribution(id: "c1", authorID: "author-1")])
        let blockList = CommunityBlockList.scratch()
        let gallery = Self.gallery(over: detail, review: CommunityReviewQueue(transport: nil), blockList: blockList)

        blockList.block("author-1", name: nil)

        #expect(gallery.photos(otherwise: []) == detail.ownGalleryPhotos)
    }
}
