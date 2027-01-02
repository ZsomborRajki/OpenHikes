//
//  CommunityReviewMissingPhotosTests.swift
//  OpenHikesTests
//
//  Photographs that did not download are published too, so the review of a
//  hike says that they are there.
//

import Foundation
@testable import OpenHikes
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Review: photographs that did not arrive", .timeLimit(.minutes(1)))
struct CommunityReviewMissingPhotosTests {
    /// Tall enough for the form to build every row.
    private static let size = CGSize(width: 390, height: 1600)

    /// The review of a hike with no photograph on this device and `onRecord` on
    /// its upload.
    private func picture(onRecord: Int) async throws -> Picture {
        let pending = CommunityPendingSubmission.stub()
        let session = CommunityHikeReviewSession(pending: pending, queue: CommunityReviewQueue(transport: nil))
        let detail = CommunityHikeDetail(
            listing: .stub(),
            route: Fixture.ridgeRoute,
            photoPins: [],
            photoFileURLs: [],
            photosOnRecord: onRecord
        )
        session.decisions.begin(loading: { _ in detail }, thenShowing: { _ in /* no map behind this */ })
        await settleDelegateHop(until: "the submission to arrive") { session.decisions.hasLoaded }
        defer { session.end() }

        let window = try HostedWindow(
            CommunityReviewView(
                pending: pending,
                transport: StubCommunityTransport(),
                preview: CommunityMapPreview(),
                review: session,
                onFinished: { /* nothing is decided here */ },
                remainsPushed: { true }
            ),
            size: Self.size
        )
        defer { window.dismiss() }
        window.render()
        let image = UIGraphicsImageRenderer(size: Self.size).image { _ in
            window.window.drawHierarchy(in: CGRect(origin: .zero, size: Self.size), afterScreenUpdates: true)
        }
        return try Picture(#require(image.cgImage))
    }

    @Test("a hike whose photographs are all missing is not shown as one without any")
    func missingIsNotNone() async throws {
        let none = try await picture(onRecord: 0)

        #expect(try await picture(onRecord: 0).rgba == none.rgba, "a render is the same twice")
        #expect(try await picture(onRecord: 3).rgba != none.rgba)
    }
}
