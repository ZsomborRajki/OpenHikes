//
//  CloudKitSubmissionNameTests.swift
//  OpenHikesTests
//
//  Every build names an upload with a UUID, and nothing else is reviewed.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Review: what an upload may be named")
struct CloudKitSubmissionNameTests {
    nonisolated private static let kinds: [CommunityUploadKind] = [.route, .photos]
    /// CloudKit takes 255 characters, and a published record's name puts a
    /// prefix in front.
    nonisolated private static let long = String(repeating: "a", count: 250)

    private static func upload(_ name: String, of kind: CommunityUploadKind) -> [CKRecord] {
        [
            kind == .route ? ReviewQueueFixture.hike("x")[0] : ReviewQueueFixture.photos("x")[0],
        ].map { original in
            let record = CKRecord(recordType: original.recordType, recordID: CKRecord.ID(recordName: name))
            for key in original.allKeys() { record[key] = original[key] }
            return record
        } + [ReviewQueueFixture.extraNotice(1, for: name, of: kind)]
    }

    @Test("an upload under any other name is not offered", arguments: kinds, [long, "upload-1", "../../x", "a/b"])
    func otherNames(of kind: CommunityUploadKind, name: String) async throws {
        let database = ScriptedCommunityDatabase(records: Self.upload(name, of: kind))

        #expect(try await database.transport.reviewQueue().isEmpty)
        #expect(
            database.requests == [.query(recordType: CommunitySchema.noticeType, resultsLimit: 50)],
            "nor asked for"
        )
    }

    /// Both spellings a UUID can have: the framework writes the first.
    @Test("an upload under a UUID is offered", arguments: kinds, [UUID().uuidString, UUID().uuidString.lowercased()])
    func uuids(of kind: CommunityUploadKind, name: String) async throws {
        let database = ScriptedCommunityDatabase(records: Self.upload(name, of: kind))

        #expect(try await database.transport.reviewQueue().count == 1)
    }

    @Test("a name too long to publish under can still be declined, and is not published", arguments: kinds)
    func longName(of kind: CommunityUploadKind) async throws {
        let database = ScriptedCommunityDatabase(records: Self.upload(Self.long, of: kind))
        var photos = CommunityPendingPhotos.stub()
        photos.photoSubmissionID = Self.long
        let set = photos

        await #expect(throws: CommunityFailure.noLongerAvailable) {
            switch kind {
            case .route:
                try await database.transport.publish(
                    .stub(submissionID: Self.long), reviewed: Fixture.ridgeRoute
                )
            case .photos:
                try await database.transport.publishPhotos(set)
            }
        }
        #expect(database.saved.isEmpty)

        try await database.transport.decline(kind, submissionID: Self.long)
        #expect(!database.contains(Self.long))
    }

    /// A record's name is not a file name.
    @Test("a set's files stay in the folder they are downloaded into")
    func filesStayInside() async throws {
        let folder = try Scratch.folder()
        let downloads = folder.appending(path: "a/b/downloads", directoryHint: .isDirectory)
        let photo = folder.appending(path: "photo.jpeg")
        try Data("photo".utf8).write(to: photo)
        let upload = ReviewQueueFixture.photos(ReviewQueueFixture.uploadName(1))[0]
        upload[CommunitySchema.PhotoSubmission.photos] = [CKAsset(fileURL: photo)]
        let original = ReviewQueueFixture.contribution(publishing: upload.recordID.recordName)
        let published = CKRecord(
            recordType: original.recordType,
            recordID: CKRecord.ID(recordName: "x/../../../outside")
        )
        for key in original.allKeys() { published[key] = original[key] }
        published[CommunitySchema.Contribution.listing] = "listing-1"

        let sets = try await ScriptedCommunityDatabase(records: [upload, published]).transport
            .contributedPhotos(for: "listing-1", excluding: [], downloadingInto: downloads)

        let file = try #require(sets.first?.photoFileURLs.first)
        #expect(file.standardizedFileURL.path.hasPrefix(downloads.standardizedFileURL.path + "/"))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }
}
