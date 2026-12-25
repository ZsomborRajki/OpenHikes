//
//  CommunityUploadQueueingTests+Support.swift
//  OpenHikesTests
//
//  The target and the stub ``CommunityUploadQueueingTests`` is built from.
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
import SwiftData

extension CommunityUploadQueueingTests {
    /// The trail a contribution in these tests is aimed at.
    static let target = CommunityPhotoTarget(
        listingID: "listing-1",
        title: "Almbachklamm",
        authorName: "Anna"
    )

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

    /// Lands an upload of `photos`, with its notice or without.
    func land(
        _ kind: CommunityUploadKind,
        _ submissionID: String,
        holding photos: [HikePhoto],
        on hike: Hike,
        isQueued: Bool = true
    ) async {
        _ = await CommunityUploadQueueing.send(
            kind,
            submissionID: submissionID,
            photoIDs: photos.map(\.id),
            of: hike,
            save: { try $0.save() },
            uploading: {
                guard isQueued else {
                    throw CommunityQueueingFailure(submissionID: submissionID, failure: .unreachable)
                }
                return submissionID
            }
        )
    }
}
