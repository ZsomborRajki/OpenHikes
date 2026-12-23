//
//  CommunityUploadQueueingTests+Cancellation.swift
//  OpenHikesTests
//
//  What a hike remembers of an upload that was cancelled before it landed.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

extension CommunityUploadQueueingTests {
    /// A cancelled upload did not name a submission, so there is nothing to
    /// remember and nothing to commit.
    @Test("an upload cancelled on its way writes nothing down", arguments: [CommunityUploadKind.route, .photos])
    func cancelledUploadRecordsNothing(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let photo = HikePhoto()
        hike.photos.append(photo)
        var saves = 0

        let outcome = await CommunityUploadQueueing.send(
            kind,
            photoIDs: [photo.id],
            of: hike,
            save: { _ in saves += 1 },
            uploading: { throw CancellationError() }
        )

        #expect(outcome == .refused(CommunityFailure(CancellationError())))
        #expect(saves == 0)
        #expect(hike[keyPath: kind.submission] == nil)
        #expect(hike[keyPath: kind.marker] == nil)
        #expect(hike.photos.allSatisfy { $0.sentToCommunityAt == nil })
    }
}
