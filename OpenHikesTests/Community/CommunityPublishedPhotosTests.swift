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

    // MARK: - Publishing again after a failure

    /// The requests a publish makes, either of which can land without the
    /// answer coming back.
    enum Request: CaseIterable {
        case rewrite, listing
    }

    @Test("a photograph put back after a failed publish goes back onto the hike", arguments: Request.allCases)
    func hikePublishedAgain(unanswered: Request) async {
        let transport = StubCommunityTransport()
        let pending = CommunityPendingSubmission.stub()
        let session = CommunityHikeReviewSession(pending: pending, queue: CommunityReviewQueue(transport: transport))
        let screen = CommunityReviewView(
            pending: pending,
            transport: transport,
            browser: CommunityBrowser(transport: nil, blockList: .scratch()),
            review: session,
            onFinished: { /* no sheet behind this */ },
            remainsPushed: { false }
        )

        await strikeOffAndPutBack(
            in: session.decisions,
            of: Review(onRecord: 3).subject,
            through: transport,
            leavingUnanswered: unanswered,
            publish: screen.publish
        )

        expectEdits(of: .route, to: pending.submissionID, on: transport)
        #expect(transport.recording.published.map(\.photoCount) == (unanswered == .listing ? [2, 3] : [3]))
    }

    @Test("a photograph put back after a failed publish goes back onto the contribution", arguments: Request.allCases)
    func contributionPublishedAgain(unanswered: Request) async {
        let transport = StubCommunityTransport()
        let pending = CommunityPendingPhotos.stub()
        let decisions = CommunityReviewDecisions<CommunityPhotoContribution>(
            submissionID: pending.photoSubmissionID,
            listing: pending.prospectiveListing,
            queue: CommunityReviewQueue(transport: transport)
        )
        let hike = Review(onRecord: 3).subject
        let screen = CommunityPhotoReviewView(
            pending: pending,
            transport: transport,
            browser: CommunityBrowser(transport: nil, blockList: .scratch()),
            decisions: decisions,
            onFinished: { /* no sheet behind this */ },
            remainsPushed: { false }
        )

        await strikeOffAndPutBack(
            in: decisions,
            of: CommunityPhotoContribution(
                id: pending.id,
                photoSubmissionID: pending.photoSubmissionID,
                authorName: pending.authorName,
                authorID: pending.authorID,
                publishedAt: pending.noticedAt,
                photoPins: hike.photoPins,
                photoFileURLs: hike.photoFileURLs,
                photosOnRecord: hike.photosOnRecord
            ),
            through: transport,
            leavingUnanswered: unanswered,
            publish: screen.publish
        )

        expectEdits(of: .photos, to: pending.photoSubmissionID, on: transport)
        #expect(transport.recording.publishedPhotos.map(\.photoCount) == (unanswered == .listing ? [2, 3] : [3]))
    }

    /// That the submission lost the second photograph and was given it back.
    private func expectEdits(
        of kind: CommunityUploadKind,
        to submissionID: String,
        on transport: StubCommunityTransport
    ) {
        let edits = transport.recording.photoEdits
        #expect(edits.map { Review.indexes(of: $0.kept) } == [[0, 2], [0, 1, 2]])
        #expect(edits.allSatisfy { $0.kind == kind && $0.submissionID == submissionID })
    }

    /// Strikes the second photograph off and publishes into a failure, then
    /// puts it back and publishes again.
    private func strikeOffAndPutBack<Subject: CommunityReviewSubject>(
        in decisions: CommunityReviewDecisions<Subject>,
        of subject: Subject,
        through transport: StubCommunityTransport,
        leavingUnanswered unanswered: Request,
        publish: () -> Void
    ) async {
        decisions.begin(loading: { _ in subject }, thenShowing: { _ in /* no map behind this */ })
        await settleDelegateHop(until: "the photographs to arrive") { decisions.hasLoaded }

        switch unanswered {
        case .rewrite:
            transport.keepPhotosResult = .failure(.unreachable)
        case .listing:
            transport.publishResult = .failure(.unreachable)
        }
        decisions.toggleRemoval(of: 1) { _ in /* no map behind this */ }
        publish()
        await settleDelegateHop(until: "the first publish to fail") { !decisions.isDeciding }
        #expect(decisions.decisionFailure != nil)

        decisions.decisionFailure = nil
        transport.keepPhotosResult = .success(())
        transport.publishResult = .success(())
        decisions.toggleRemoval(of: 1) { _ in /* no map behind this */ }
        publish()
        await settleDelegateHop(until: "the second publish to land") { !decisions.isDeciding }
        #expect(decisions.decisionFailure == nil)
        decisions.end()
    }
}

/// One review, and what its publishes sent to the submission's record.
@MainActor
private final class Review {
    private static let files = (0..<4).map { URL(fileURLWithPath: "/tmp/community-review/photo-\($0).jpeg") }

    let subject: CommunityHikeDetail
    private let decisions = CommunityReviewDecisions<CommunityHikeDetail>(
        submissionID: "submission-1",
        listing: .stub(),
        queue: CommunityReviewQueue(transport: nil)
    )
    /// The photographs each rewrite kept, by their place in the download.
    private(set) var rewrites: [[Int?]] = []

    init(onRecord: Int, downloaded: Int? = nil, pinned: Int? = nil) {
        let arrived = Array(Self.files.prefix(downloaded ?? onRecord))
        subject = CommunityHikeDetail(
            listing: .stub(),
            route: [],
            photoPins: (0..<(pinned ?? arrived.count)).map { _ in
                CommunityPhotoPin(capturedAt: .distantPast, coordinate: nil)
            },
            photoFileURLs: arrived,
            photosOnRecord: onRecord
        )
    }

    /// Which of the downloaded photographs a rewrite kept.
    static func indexes(of kept: [CommunityKeptPhoto]) -> [Int?] {
        kept.map { files.firstIndex(of: $0.fileURL) }
    }

    func toggleRemoval(of index: Int) {
        decisions.toggleRemoval(of: index) { _ in /* no map behind this */ }
    }

    func publishedCount() async throws -> Int {
        try await decisions.publishedPhotoCount(of: subject) { kept, _ in
            rewrites.append(Self.indexes(of: kept))
        }
    }
}
