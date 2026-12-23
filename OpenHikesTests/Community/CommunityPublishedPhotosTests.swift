//
//  CommunityPublishedPhotosTests.swift
//  OpenHikesTests
//
//  What a published listing may claim about its photographs, and when the
//  record is rewritten to make that claim true.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Published photo count")
struct CommunityPublishedPhotosTests {
    @Test("a whole download with nothing struck off leaves the record alone")
    func nothingRemoved() async throws {
        let review = Review(onRecord: 3)

        #expect(try await review.publishedCount() == 3)
        #expect(review.rewrites.isEmpty, "there is nothing to rewrite it to")
    }

    @Test("a removal rewrites the record and counts what is left")
    func removalRewrites() async throws {
        let review = Review(onRecord: 3)
        review.toggleRemoval(of: 1)

        #expect(try await review.publishedCount() == 2)
        #expect(review.rewrites == [[0, 2]])
    }

    @Test("striking every photograph off publishes a hike with none")
    func removingEverything() async throws {
        let review = Review(onRecord: 2)
        review.toggleRemoval(of: 0)
        review.toggleRemoval(of: 1)

        #expect(try await review.publishedCount() == 0)
        #expect(review.rewrites == [[]])
    }

    /// The first publish failed once its rewrite had landed, on the listing or
    /// on the rewrite's own lost answer, and the record has two photographs.
    @Test("a photograph put back after a failed publish goes back onto the record", arguments: [true, false])
    func puttingBackAfterAFailedPublish(rewriteAnswers: Bool) async throws {
        let review = Review(onRecord: 3)
        review.toggleRemoval(of: 1)
        review.rewriteAnswers = rewriteAnswers
        let first = try? await review.publishedCount()
        #expect(first == (rewriteAnswers ? 2 : nil))

        review.toggleRemoval(of: 1)
        review.rewriteAnswers = true
        #expect(try await review.publishedCount() == 3)
        #expect(review.rewrites == [[0, 2], [0, 1, 2]])
    }

    @Test("an incomplete download claims what the record has, not what arrived")
    func incompleteDownloadCountsTheRecord() async throws {
        let review = Review(onRecord: 3, downloaded: 2)

        #expect(
            try await review.publishedCount() == 3,
            "the record keeps every asset, so a listing saying 2 hides a photograph anybody can still fetch"
        )
        #expect(review.rewrites.isEmpty, "the missing one would be deleted by a rewrite")
    }

    @Test("a removal on an incomplete download changes nothing")
    func removalOnAnIncompleteDownload() async throws {
        let review = Review(onRecord: 4, downloaded: 3)
        review.toggleRemoval(of: 0)

        #expect(try await review.publishedCount() == 4)
        #expect(review.rewrites.isEmpty)
    }

    @Test("a removal where the pins and the photographs disagree changes nothing")
    func removalWithoutPins() async throws {
        let review = Review(onRecord: 3, pinned: 2)
        review.toggleRemoval(of: 0)

        #expect(try await review.publishedCount() == 3)
        #expect(review.rewrites.isEmpty, "there is nothing to pair the kept ones with")
    }

    /// Which is why the count is the size of the kept set and not a
    /// subtraction.
    @Test("an index outside the downloaded set is ignored")
    func indexOutsideTheSet() async throws {
        let review = Review(onRecord: 2)
        review.toggleRemoval(of: 0)
        review.toggleRemoval(of: 7)

        #expect(try await review.publishedCount() == 1)
        #expect(review.rewrites == [[1]])
    }

    @Test("a submission with no photographs publishes none")
    func noPhotographs() async throws {
        let review = Review(onRecord: 0)

        #expect(try await review.publishedCount() == 0)
        #expect(review.rewrites.isEmpty)
    }
}

/// One review, and what its publishes sent to the submission's record.
@MainActor
private final class Review {
    private let files: [URL]
    private let subject: CommunityHikeDetail
    private let decisions = CommunityReviewDecisions<CommunityHikeDetail>(listing: .stub())
    /// The photographs each rewrite kept, by their place in the download.
    private(set) var rewrites: [[Int]] = []
    /// Whether a rewrite that lands also says so.
    var rewriteAnswers = true

    init(onRecord: Int, downloaded: Int? = nil, pinned: Int? = nil) {
        files = (0..<(downloaded ?? onRecord)).map { URL(fileURLWithPath: "/tmp/community-review/photo-\($0).jpeg") }
        subject = CommunityHikeDetail(
            listing: .stub(),
            route: [],
            photoPins: (0..<(pinned ?? files.count)).map { _ in
                CommunityPhotoPin(capturedAt: .distantPast, coordinate: nil)
            },
            photoFileURLs: files,
            photosOnRecord: onRecord
        )
    }

    func toggleRemoval(of index: Int) {
        decisions.toggleRemoval(of: index) { _ in /* no map behind this */ }
    }

    func publishedCount() async throws -> Int {
        try await decisions.publishedPhotoCount(of: subject) { kept, _ in
            rewrites.append(kept.compactMap { files.firstIndex(of: $0.fileURL) })
            if !rewriteAnswers { throw CommunityFailure.unreachable }
        }
    }
}
