//
//  CloudKitReviewedRouteTests.swift
//  OpenHikesTests
//
//  What everybody is shown of a hike comes from the route its reviewer saw.
//

import CloudKit
import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Review: the reviewed route is what is published")
struct CloudKitReviewedRouteTests {
    private static let listing = CommunitySchema.Listing.recordName(forSubmission: name)
    nonisolated private static let name = ReviewQueueFixture.uploadName(1)
    private static let elsewhere = CLLocation(latitude: -33.9, longitude: 18.4)
    private static let otherLine = [
        RouteCoordinate(latitude: 49, longitude: 2),
        RouteCoordinate(latitude: 50, longitude: 3),
        RouteCoordinate(latitude: 49, longitude: 4),
    ]

    private let folder: URL

    init() throws {
        folder = try Scratch.folder()
    }

    /// An upload of `Fixture.ridgeRoute` whose other fields say what they are
    /// told to.
    private func database(
        start: CLLocation?,
        distance: Double?,
        outline: String?
    ) throws -> ScriptedCommunityDatabase {
        let records = ReviewQueueFixture.hike(Self.name)
        let file = folder.appending(path: "route.json")
        try JSONEncoder().encode(CommunityRouteDocument(route: Fixture.ridgeRoute)).write(to: file)
        records[0][CommunitySchema.Submission.route] = CKAsset(fileURL: file)
        records[0][CommunitySchema.Submission.startLocation] = start
        records[0][CommunitySchema.Submission.distanceMeters] = distance
        records[0][CommunitySchema.Submission.routeOutline] = outline
        return ScriptedCommunityDatabase(records: records)
    }

    /// Opens the one queued hike, as a reviewer does.
    private func open(
        in database: ScriptedCommunityDatabase
    ) async throws -> (row: CommunityPendingSubmission, detail: CommunityHikeDetail) {
        let queue = try await database.transport.reviewQueue()
        let row = ReviewQueueFixture.stamped(try #require(queue.hikes.first))
        let detail = try await database.transport.detail(
            ofPending: row, downloadingInto: folder.appending(path: "downloads")
        )
        return (row, detail)
    }

    private func expectTheRoutesOwn(in database: ScriptedCommunityDatabase) async throws {
        let first = try #require(Fixture.ridgeRoute.first)
        let live = try #require(database.record(named: Self.listing).flatMap(CommunityListing.init(record:)))
        #expect(live.latitude == first.latitude)
        #expect(live.longitude == first.longitude)
        #expect(live.distanceMeters == Fixture.ridgeRoute.lengthMeters)
        let outlines = try await database.transport.outlines(for: [live])
        let drawn = try #require(CommunityRouteOutline.encoded(Fixture.ridgeRoute))
        #expect(outlines[live.id] == CommunityRouteOutline.decodedRoute(drawn))
    }

    @Test("a start, a length and an outline that are not the route's are not published")
    func theRouteDecides() async throws {
        let database = try database(
            start: Self.elsewhere, distance: 250_000, outline: CommunityRouteOutline.encoded(Self.otherLine)
        )
        let (row, detail) = try await open(in: database)
        #expect(detail.listing.distanceMeters == detail.route.lengthMeters, "and the reviewer reads the real length")

        try await database.transport.publish(row, reviewed: detail.route)

        try await expectTheRoutesOwn(in: database)
        let title = database.record(named: Self.name)?[CommunitySchema.Submission.title] as? String
        #expect(title == Self.name, "nothing else of the upload is written")
    }

    /// Early uploads have no outline, and an upload of no start would be listed
    /// where nobody looks.
    @Test("an upload without those fields is published with the route's")
    func absentFields() async throws {
        let database = try database(start: nil, distance: nil, outline: nil)
        let (row, detail) = try await open(in: database)

        try await database.transport.publish(row, reviewed: detail.route)

        try await expectTheRoutesOwn(in: database)
    }

    @Test("an upload of the app's own costs no extra request")
    func ownUpload() async throws {
        let first = try #require(Fixture.ridgeRoute.first)
        let database = try database(
            start: CLLocation(latitude: first.latitude, longitude: first.longitude),
            distance: Fixture.ridgeRoute.lengthMeters,
            outline: CommunityRouteOutline.encoded(Fixture.ridgeRoute)
        )
        let (row, detail) = try await open(in: database)
        database.forgetRequests()

        try await database.transport.publish(row, reviewed: detail.route)

        #expect(database.requests == [
            .fetch(
                recordNames: [Self.name],
                desiredKeys: [CommunitySchema.Submission.title, CommunitySchema.Submission.routeOutline]
            ),
            .save(recordType: CommunitySchema.listingType),
            .delete(recordName: ReviewQueueFixture.noticeName(for: Self.name)),
        ])
        try await expectTheRoutesOwn(in: database)
    }

    /// The listing makes the outline everybody's.
    @Test("an outline that cannot be corrected keeps the hike from being published")
    func outlineRefused() async throws {
        let database = try database(
            start: nil, distance: nil, outline: CommunityRouteOutline.encoded(Self.otherLine)
        )
        let (row, detail) = try await open(in: database)
        database.refuseSaves(of: CommunitySchema.submissionType, with: CKError(.networkFailure))

        await #expect(throws: CommunityFailure.unreachable) {
            try await database.transport.publish(row, reviewed: detail.route)
        }

        #expect(database.recordNames(of: CommunitySchema.listingType).isEmpty)
        #expect(database.contains(ReviewQueueFixture.noticeName(for: Self.name)), "the queue entry stays")
    }

    /// A build before this one can have left a listing with the upload's own.
    @Test("publishing again over a listing that is there corrects it")
    func correctsALiveListing() async throws {
        let database = try database(start: Self.elsewhere, distance: 250_000, outline: nil)
        let live = CKRecord(
            recordType: CommunitySchema.listingType, recordID: CKRecord.ID(recordName: Self.listing)
        )
        let (row, detail) = try await open(in: database)
        live[CommunitySchema.Listing.submission] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: Self.name), action: .none
        )
        live[CommunitySchema.Listing.title] = row.title
        live[CommunitySchema.Listing.authorID] = row.authorID
        live[CommunitySchema.Listing.photoCount] = Int64(0)
        live[CommunitySchema.Listing.location] = Self.elsewhere
        live[CommunitySchema.Listing.distanceMeters] = 250_000.0
        database.insert([live])

        try await database.transport.publish(row, reviewed: detail.route)

        try await expectTheRoutesOwn(in: database)
    }

    @Test("a repeat of what is already live saves nothing more")
    func unchangedRepeat() async throws {
        let database = try database(start: nil, distance: nil, outline: nil)
        let (row, detail) = try await open(in: database)
        try await database.transport.publish(row, reviewed: detail.route)
        let saves = database.saved.count

        try await database.transport.publish(row, reviewed: detail.route)

        #expect(database.saved.count == saves + 1, "the one that finds the listing there")
    }

    @Test("a route with no line is not published")
    func noRoute() async throws {
        let database = try database(start: nil, distance: nil, outline: nil)
        let (row, _) = try await open(in: database)

        await #expect(throws: CommunityFailure.nothingToShare) {
            try await database.transport.publish(row, reviewed: [])
        }

        #expect(database.saved.isEmpty)
    }
}
