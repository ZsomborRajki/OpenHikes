//
//  CommunityUploadQueueingTests+Cancellation.swift
//  OpenHikesTests
//
//  What a hike remembers of an upload that was cancelled before it began.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension CommunityUploadQueueingTests {
    /// The transport reports a cancellation as one only while nothing can have
    /// landed, so the name saved for it goes again.
    @Test("an upload cancelled before it began leaves nothing on the hike", arguments: [
        CommunityUploadKind.route, .photos,
    ])
    func cancelledUploadRecordsNothing(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let photo = HikePhoto()
        hike.photos.append(photo)

        let outcome = await CommunityUploadQueueing.send(
            kind,
            submissionID: "submission-7",
            photoIDs: [photo.id],
            of: hike,
            save: { try $0.save() },
            uploading: { throw CancellationError() }
        )

        #expect(outcome == .refused(CommunityFailure(CancellationError())))
        #expect(!context.hasChanges)
        #expect(hike[keyPath: kind.unanswered] == nil)
        #expect(hike[keyPath: kind.submission] == nil)
        #expect(hike[keyPath: kind.marker] == nil)
        #expect(hike.photos.allSatisfy { $0.sentToCommunityAt == nil })
    }
}
