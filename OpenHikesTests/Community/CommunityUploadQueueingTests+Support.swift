//
//  CommunityUploadQueueingTests+Support.swift
//  OpenHikesTests
//
//  The hikes, listings and stubs ``CommunityUploadQueueingTests`` is built
//  from.
//
//  An extension of the suite rather than a type of its own, because the tests
//  read these as their own and a second type would have to be handed round.
//  What separates this file is length alone: `type_body_length` counts a
//  suite's own body and not its extensions, so the fixtures live here and the
//  file with the assertions stays under the limit.
//

import Foundation
@testable import OpenHikes
import OpenHikesData

extension CommunityUploadQueueingTests {
    /// Named rather than inline because `no_magic_numbers` skips a `@Test`
    /// body and a suite's own, and this is an extension of one.
    private static let listingLatitude = 47.7
    private static let listingLongitude = 18.9

    /// The trail a contribution in these tests is aimed at.
    static let target = CommunityPhotoTarget(
        listingID: "listing-1",
        title: "Almbachklamm",
        authorName: "Anna"
    )

    /// The listing a reviewer's approval would have made for `submissionID`.
    func listing(id: String, submissionID: String) -> CommunityListing {
        CommunityListing(
            id: id,
            submissionID: submissionID,
            title: "Pilis Ridge",
            authorName: "Anna",
            authorID: "author-1",
            hikeDate: .now,
            distanceMeters: 1000,
            photoCount: 0,
            latitude: Self.listingLatitude,
            longitude: Self.listingLongitude,
            publishedAt: .now
        )
    }

    /// A stub whose upload lands and whose first notice does not.
    ///
    /// `script` is one answer per notice write, across the upload's own notice
    /// and every repair after it; see ``StubCommunityTransport/queueingScript``.
    func stubFailingTheNotice(
        submissionID: String,
        script: [CommunityFailure?] = [.unreachable]
    ) -> StubCommunityTransport {
        let transport = StubCommunityTransport()
        transport.submissionResult = .success(submissionID)
        transport.queueingScript = script
        return transport
    }
}
