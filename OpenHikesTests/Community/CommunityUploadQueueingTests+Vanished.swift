//
//  CommunityUploadQueueingTests+Vanished.swift
//  OpenHikesTests
//
//  An upload that is gone by the time its notice is saved, where what the form
//  offers next depends on what the hike is left with.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension CommunityUploadQueueingTests {
    /// Kept as owed, the form would offer to finish an upload it has just said
    /// can be sent again.
    @Test("an upload gone by its own notice leaves nothing on the hike", arguments: [
        CommunityUploadKind.route, .photos,
    ])
    func uploadGoneByItsOwnNoticeRecordsNothing(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        let outcome = await send(kind, of: hike) {
            throw CommunityQueueingFailure(submissionID: "submission-7", failure: .uploadGone)
        }

        #expect(outcome == .refused(.uploadGone))
        #expect(hike[keyPath: kind.submission] == nil)
        #expect(hike[keyPath: kind.unanswered] == nil)
        #expect(kind.pendingSubmissionID(of: hike) == nil)
        #expect(hike.photos.allSatisfy { $0.sentToCommunityAt == nil })
    }

    /// A hike has one submission at a time, and photographs can be sent in any
    /// number of sets.
    @Test(
        "a vanished upload can be sent again unless another device has shared the hike",
        arguments: zip([CommunityUploadKind.route, .photos], [CommunityFailure.alreadyShared, .uploadGone])
    )
    func vanishedBesideAnotherDevicesUpload(_ kind: CommunityUploadKind, expected: CommunityFailure) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        _ = await send(kind, of: hike) { throw CommunityUnansweredUpload(failure: .unreachable) }
        hike[keyPath: kind.submission] = "submission-elsewhere"
        let transport = StubCommunityTransport()
        transport.queueingScript = [.uploadGone]

        let outcome = await CommunityUploadQueueing.finish(kind, hike: hike, transport: transport)

        #expect(outcome == .refused(expected))
        #expect(hike[keyPath: kind.submission] == "submission-elsewhere")
        #expect(kind.pendingSubmissionID(of: hike) == nil)
    }

    private func send(
        _ kind: CommunityUploadKind,
        of hike: Hike,
        uploading: () async throws -> String
    ) async -> CommunitySendOutcome {
        let photo = HikePhoto()
        hike.photos.append(photo)
        return await CommunityUploadQueueing.send(
            kind,
            submissionID: "submission-7",
            photoIDs: [photo.id],
            of: hike,
            save: { try $0.save() },
            uploading: uploading
        )
    }
}
