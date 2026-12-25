//
//  CommunityUploadQueueingTests+Support.swift
//  OpenHikesTests
//
//  What the files of ``CommunityUploadQueueingTests`` build their uploads with.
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
