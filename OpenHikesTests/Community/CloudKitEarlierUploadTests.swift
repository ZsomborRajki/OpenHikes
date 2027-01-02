//
//  CloudKitEarlierUploadTests.swift
//  OpenHikesTests
//
//  Uploads of the builds that are out, from 1.6 on, through the whole review.
//

import CloudKit
import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

/// Up to 1.8.1 a submission was made without a name, and CloudKit gave it one.
/// The fields here are the ones those builds write.
@MainActor
@Suite("Review: uploads of the builds that are out")
struct CloudKitEarlierUploadTests {
    nonisolated private static let kinds: [CommunityUploadKind] = [.route, .photos]
    private static let walked = Date(timeIntervalSince1970: 1_750_000_000)

    private let folder: URL

    init() throws {
        folder = try Scratch.folder()
    }

    private func asset(_ name: String, _ contents: Data) throws -> CKAsset {
        let file = folder.appending(path: name)
        try contents.write(to: file)
        return CKAsset(fileURL: file)
    }

    /// - Returns: The name CloudKit gave the submission, and the records.
    private func upload(of kind: CommunityUploadKind) throws -> (name: String, records: [CKRecord]) {
        let first = try #require(Fixture.ridgeRoute.first)
        let start = CLLocation(latitude: first.latitude, longitude: first.longitude)
        let submission = CKRecord(recordType: kind.submissionType)
        submission[CommunitySchema.Submission.authorName] = "Anna"
        switch kind {
        case .route:
            submission[CommunitySchema.Submission.title] = "Pilis Ridge"
            submission[CommunitySchema.Submission.trackDescription] = "Wet rock after rain."
            submission[CommunitySchema.Submission.hikeDate] = Self.walked
            submission[CommunitySchema.Submission.distanceMeters] = Fixture.ridgeRoute.lengthMeters + 12
            submission[CommunitySchema.Submission.startLocation] = start
            submission[CommunitySchema.Submission.routeOutline] = CommunityRouteOutline.encoded(Fixture.ridgeRoute)
            submission[CommunitySchema.Submission.route] = try asset("route.json", Data(Self.routeJSON().utf8))
        case .photos:
            submission[CommunitySchema.PhotoSubmission.listing] = "listing-1"
            submission[CommunitySchema.PhotoSubmission.takenOn] = Self.walked
            submission[CommunitySchema.PhotoSubmission.location] = start
        }
        submission[kind.photoPinsField] = try asset("photoPins.json", Data("""
        [{"capturedAt":\(Self.walked.timeIntervalSinceReferenceDate),"latitude":47.6,"longitude":12.8},\
        {"capturedAt":\(Self.walked.timeIntervalSinceReferenceDate)}]
        """.utf8))
        submission[kind.photosField] = [
            try asset("photo-0.jpeg", Data("0".utf8)), try asset("photo-1.jpeg", Data("1".utf8)),
        ]
        let name = submission.recordID.recordName
        let notice = CKRecord(
            recordType: CommunitySchema.noticeType, recordID: CKRecord.ID(recordName: "notice-\(name)")
        )
        notice[kind.noticeField] = CKRecord.Reference(record: submission, action: .deleteSelf)
        return (name, [submission, notice])
    }

    /// The document as 1.6 wrote it, motion and places included.
    private static func routeJSON() -> String {
        let points = Fixture.ridgeRoute.map { point in
            """
            {"latitude":\(point.latitude),"longitude":\(point.longitude),"elevation":800,\
            "timestamp":\(walked.timeIntervalSinceReferenceDate),"motion":"nonPedestrian"}
            """
        }
        return """
        {"route":[\(points.joined(separator: ","))],"places":[{"id":"\(UUID().uuidString)",\
        "latitude":47.6,"longitude":12.8,"name":"Hut","note":"","osmElementType":"node","osmElementID":42,\
        "osmTags":{"website":"https://example.org"}}]}
        """
    }

    @Test("a hike is queued, opened and published")
    func publishesAHike() async throws {
        let (name, records) = try upload(of: .route)
        let database = ScriptedCommunityDatabase(records: records)

        let row = ReviewQueueFixture.stamped(try #require(try await database.transport.reviewQueue().hikes.first))
        let detail = try await database.transport.detail(ofPending: row, downloadingInto: folder.appending(path: "d"))
        #expect(detail.route.count == Fixture.ridgeRoute.count)
        #expect(detail.places.map(\.name) == ["Hut"])
        #expect(detail.photoPins.map(\.capturedAt) == [Self.walked, Self.walked])
        #expect(detail.photoPins.map { $0.coordinate != nil } == [true, false])
        try await database.transport.publish(row, reviewed: detail.route)

        #expect(database.contains("listing-\(name)"))
        #expect(!database.contains(row.id))
        #expect(!database.requests.contains { if case .modify = $0 { true } else { false } }, "its outline is right")
    }

    @Test("a set of photographs is queued, opened and published")
    func publishesPhotographs() async throws {
        let (name, records) = try upload(of: .photos)
        let database = ScriptedCommunityDatabase(records: records)

        let row = ReviewQueueFixture.stamped(
            try #require(try await database.transport.reviewQueue().photographs.first)
        )
        let opened = try await database.transport.photos(ofPending: row, downloadingInto: folder.appending(path: "d"))
        #expect(opened.photoFileURLs.count == 2)
        try await database.transport.publishPhotos(row)

        #expect(database.contains("contribution-\(name)"))
    }

    @Test("either is declined", arguments: kinds)
    func declines(_ kind: CommunityUploadKind) async throws {
        let (name, records) = try upload(of: kind)
        let database = ScriptedCommunityDatabase(records: records)

        try await database.transport.decline(kind, submissionID: name)

        #expect(!database.contains(name))
    }

    /// Up to 1.8 a publication had a name of CloudKit's making as well.
    @Test("either is taken down, under a published name CloudKit made", arguments: kinds)
    func takesDown(_ kind: CommunityUploadKind) async throws {
        let (name, records) = try upload(of: kind)
        let published = kind == .route
            ? ReviewQueueFixture.listing(publishing: name) : ReviewQueueFixture.contribution(publishing: name)
        let database = ScriptedCommunityDatabase(records: records + [published])

        let outcome = try await database.transport.takeDown(
            kind, published: published.recordID.recordName, submissionID: name
        )

        #expect(outcome == .complete)
        #expect(!database.contains(name))
    }
}
