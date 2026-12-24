//
//  CommunityReviewKeptPhotosTests.swift
//  OpenHikesTests
//
//  How many photographs a review says would go, and which pins it puts on the
//  map for them.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Community review: kept photographs")
struct CommunityReviewKeptPhotosTests {
    /// Three photographs, the middle one with nowhere to stand.
    private static let pins = [
        CommunityPhotoPin(capturedAt: .distantPast, coordinate: .init(latitude: 47.6, longitude: 12.8)),
        CommunityPhotoPin(capturedAt: .distantPast, coordinate: nil),
        CommunityPhotoPin(capturedAt: .distantPast, coordinate: .init(latitude: 47.7, longitude: 12.9)),
    ]
    private static let files = pins.indices.map { URL(fileURLWithPath: "/tmp/community-review/photo-\($0).jpeg") }

    @Test("a hike's review counts and pins what is left of it")
    func hike() async {
        await expectKeptPhotos(of: CommunityHikeDetail(
            listing: .stub(),
            route: Fixture.ridgeRoute,
            photoPins: Self.pins,
            photoFileURLs: Self.files,
            photosOnRecord: Self.files.count
        ))
    }

    @Test("a contribution's review counts and pins what is left of it")
    func contribution() async {
        await expectKeptPhotos(of: CommunityPhotoContribution(
            id: "contribution-1",
            photoSubmissionID: "submission-1",
            authorName: "Aino",
            authorID: "author-1",
            publishedAt: .distantPast,
            photoPins: Self.pins,
            photoFileURLs: Self.files
        ))
    }

    private func expectKeptPhotos<Subject: CommunityReviewSubject>(of subject: Subject) async {
        let decisions = CommunityReviewDecisions<Subject>(
            submissionID: "submission-1",
            listing: .stub(),
            queue: CommunityReviewQueue(transport: nil)
        )
        #expect(decisions.keptPhotoCount == 0, "nothing has arrived")

        decisions.begin(loading: { _ in subject }, thenShowing: { _ in /* no map behind this */ })
        await settleDelegateHop(until: "the photographs to arrive") { decisions.hasLoaded }
        #expect(decisions.keptPhotoCount == 3)
        #expect(decisions.keptPreviewPhotos(of: subject).map(\.index) == [0, 2])

        decisions.toggleRemoval(of: 0) { _ in /* no map behind this */ }
        #expect(decisions.keptPhotoCount == 2)
        #expect(decisions.keptPreviewPhotos(of: subject).map(\.index) == [2])
        #expect(decisions.keptPreviewPhotos(of: subject).map(\.fileURL) == [Self.files[2]])
        decisions.end()
    }
}
