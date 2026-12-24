//
//  CloudKitCommunityTransportReadingTests.swift
//  OpenHikesTests
//
//  What looking for something shared, opening it, and asking what became of an
//  upload each ask the public database for.
//

import CloudKit
import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

/// A submission is only ever asked for by its name: an index on its type would
/// list every upload nobody has reviewed (``CommunitySchema``).
@MainActor
@Suite("Community: what a read asks for")
struct CloudKitCommunityTransportReadingTests {
    private let folder: URL
    private var downloads: URL { folder.appending(path: "downloads", directoryHint: .isDirectory) }

    init() throws {
        folder = try Scratch.folder()
    }

    private func asset(_ name: String, _ contents: Data) throws -> CKAsset {
        let file = folder.appending(path: name)
        try contents.write(to: file)
        return CKAsset(fileURL: file)
    }

    /// One queued hike with its route and one photograph.
    private func hike(_ submissionID: String) throws -> [CKRecord] {
        let records = ReviewQueueFixture.hike(submissionID)
        records[0][CommunitySchema.Submission.route] = try asset(
            "route.json",
            JSONEncoder().encode(CommunityRouteDocument(route: Fixture.ridgeRoute))
        )
        records[0][CommunitySchema.Submission.photos] = [try asset("photo.jpeg", Data("photo".utf8))]
        return records
    }

    /// One queued set of one photograph, sent for `listing-1`.
    private func photos(_ submissionID: String) throws -> [CKRecord] {
        let records = ReviewQueueFixture.photos(submissionID)
        records[0][CommunitySchema.PhotoSubmission.photos] = [
            try asset("\(submissionID).jpeg", Data(submissionID.utf8)),
        ]
        return records
    }

    private func contribution(publishing submissionID: String) -> CKRecord {
        let record = ReviewQueueFixture.contribution(publishing: submissionID)
        record[CommunitySchema.Contribution.listing] = "listing-1"
        return record
    }

    /// A published hike that starts at a latitude.
    private func listing(_ title: String, latitude: Double) -> CKRecord {
        let record = ReviewQueueFixture.listing(publishing: title)
        record[CommunitySchema.Listing.title] = title
        record[CommunitySchema.Listing.location] = CLLocation(latitude: latitude, longitude: 12)
        return record
    }

    // MARK: - Looking

    @Test("a nearby search asks for the hikes within its circle, the nearest first")
    func nearby() async throws {
        let database = ScriptedCommunityDatabase(records: [
            listing("Ridge Loop", latitude: 47.01),
            listing("Far Ridge", latitude: 48),
        ])

        let answer = try await database.transport.listings(
            near: CommunitySearchArea(
                coordinate: CLLocationCoordinate2D(latitude: 47, longitude: 12),
                radiusMeters: 10_000
            ),
            limit: 20,
            excluding: [],
            scope: .publishedOnly,
            firstHalf: { _ in /* one source, so never called */ }
        )

        #expect(answer.listings.map(\.title) == ["Ridge Loop"])
        #expect(database.requests == [.query(recordType: CommunitySchema.listingType, resultsLimit: 20)])
        let order = try #require(database.queries.first?.sortDescriptors?.first as? CKLocationSortDescriptor)
        #expect(order.key == CommunitySchema.Listing.location)
        #expect(order.relativeLocation.coordinate.latitude == 47)
    }

    @Test("a title search asks for the hikes with the words typed, the newest first")
    func title() async throws {
        let database = ScriptedCommunityDatabase(records: [
            listing("Pilis Ridge", latitude: 47),
            listing("Valley Walk", latitude: 47),
        ])

        let answer = try await database.transport.listings(
            matching: " ridge ",
            near: nil,
            limit: 20,
            excluding: [],
            firstHalf: { _ in /* one source, so never called */ }
        )

        #expect(answer.listings.map(\.title) == ["Pilis Ridge"])
        #expect(database.requests == [.query(recordType: CommunitySchema.listingType, resultsLimit: 20)])
        let order = try #require(database.queries.first?.sortDescriptors?.first)
        #expect(order.key == CommunitySchema.Listing.publishedAt)
        #expect(!order.ascending)
    }

    // MARK: - Opening

    @Test("a hike is opened by its submission's name, from the list and from the queue")
    func opensAHike() async throws {
        let database = ScriptedCommunityDatabase(records: try hike("hike-1"))

        let listed = try await database.transport.detail(
            for: .stub(submissionID: "hike-1"),
            downloadingInto: downloads
        )
        let queued = try await database.transport.detail(
            ofPending: .stub(submissionID: "hike-1"),
            downloadingInto: downloads
        )

        #expect(database.requests == [.open(recordName: "hike-1"), .open(recordName: "hike-1")])
        for detail in [listed, queued] {
            #expect(detail.route.count == Fixture.ridgeRoute.count)
            #expect(detail.photoFileURLs.count == 1)
        }
    }

    @Test("photographs under review are opened by their submission's name")
    func opensPhotographs() async throws {
        let database = ScriptedCommunityDatabase(records: try photos("photo-submission-1"))

        let opened = try await database.transport.photos(ofPending: .stub(), downloadingInto: downloads)

        #expect(database.requests == [.open(recordName: "photo-submission-1")])
        #expect(opened.photoFileURLs.count == 1)
    }

    @Test("what is not there any more says so, and a refusal is not that")
    func cannotOpen() async throws {
        let database = ScriptedCommunityDatabase()
        await #expect(throws: CommunityFailure.noLongerAvailable) {
            try await database.transport.detail(for: .stub(), downloadingInto: downloads)
        }
        await #expect(throws: CommunityFailure.noLongerAvailable) {
            try await database.transport.photos(ofPending: .stub(), downloadingInto: downloads)
        }

        database.refuseFetches(with: CKError(.permissionFailure))
        await #expect(throws: CommunityFailure.notPermitted) {
            try await database.transport.detail(for: .stub(), downloadingInto: downloads)
        }
        await #expect(throws: CommunityFailure.notPermitted) {
            try await database.transport.photos(ofPending: .stub(), downloadingInto: downloads)
        }
    }

    // MARK: - What became of an upload

    @Test("an upload's publication is found through the submission it names, asking for one record")
    func findsAPublication() async throws {
        let published = listing("hike-1", latitude: 47)
        let set = contribution(publishing: "photos-1")
        let database = ScriptedCommunityDatabase(records: [published, set])

        let answer = { (kind: CommunityUploadKind, submissionID: String) in
            try await database.transport.publishedRecord(of: kind, submissionID: submissionID)
        }
        #expect(try await answer(.route, "hike-1") == published.recordID.recordName)
        #expect(try await answer(.photos, "photos-1") == set.recordID.recordName)
        #expect(try await answer(.route, "hike-2") == nil)
        #expect(try await answer(.photos, "photos-2") == nil)

        let listings = ScriptedCommunityDatabase.Request.query(
            recordType: CommunitySchema.listingType,
            resultsLimit: 1
        )
        let sets = ScriptedCommunityDatabase.Request.query(
            recordType: CommunitySchema.contributionType,
            resultsLimit: 1
        )
        #expect(database.requests == [listings, sets, listings, sets])
    }

    /// It is live and in nobody's list, so its author is not told that others
    /// can see the hike.
    @Test("a listing that cannot be read is not said to be published")
    func unreadableListing() async throws {
        let published = listing("hike-1", latitude: 47)
        published[CommunitySchema.Listing.authorID] = nil
        let database = ScriptedCommunityDatabase(records: [published])

        #expect(try await database.transport.publishedRecord(of: .route, submissionID: "hike-1") == nil)
    }

    @Test("a question that fails is not an answer of unpublished", arguments: [CommunityUploadKind.route, .photos])
    func failedQuestion(about kind: CommunityUploadKind) async throws {
        let database = ScriptedCommunityDatabase()
        database.refuseQueries(of: CommunitySchema.listingType, with: CKError(.networkFailure))
        database.refuseQueries(of: CommunitySchema.contributionType, with: CKError(.networkFailure))

        await #expect(throws: CommunityFailure.unreachable) {
            try await database.transport.publishedRecord(of: kind, submissionID: "submission-1")
        }
    }

    // MARK: - Several at once

    @Test("a page's outlines come in one fetch of that field alone")
    func outlines() async throws {
        let records = try hike("hike-1") + hike("hike-2")
        records[0][CommunitySchema.Submission.routeOutline] = CommunityRouteOutline.encoded(Fixture.ridgeRoute)
        let database = ScriptedCommunityDatabase(records: records)

        let outlines = try await database.transport.outlines(for: [
            .stub(id: "listing-1", submissionID: "hike-1"),
            .stub(id: "listing-1-again", submissionID: "hike-1"),
            .stub(id: "listing-2", submissionID: "hike-2"),
            .stub(id: "listing-gone", submissionID: "hike-gone"),
        ])

        #expect(Set(outlines.keys) == ["listing-1", "listing-1-again"])
        #expect(database.requests.count == 1)
        guard case .fetch(let names, let desiredKeys)? = database.requests.first else {
            Issue.record("the outlines were not fetched by name")
            return
        }
        #expect(names.sorted() == ["hike-1", "hike-2", "hike-gone"], "each submission once")
        #expect(desiredKeys == [CommunitySchema.Submission.routeOutline], "and none of its files")
    }

    @Test("a hike's contributed photographs are downloaded in one fetch, without a blocked contributor's")
    func contributedPhotos() async throws {
        let names = ["photos-1", "photos-2", "photos-3"]
        let database = ScriptedCommunityDatabase(
            records: try names.flatMap(photos) + names.map(contribution(publishing:))
        )

        let sets = try await database.transport.contributedPhotos(
            for: "listing-1",
            excluding: ["author-photos-2"],
            downloadingInto: downloads
        )

        #expect(sets.map(\.photoSubmissionID) == ["photos-1", "photos-3"])
        #expect(sets.allSatisfy { $0.photoFileURLs.count == 1 })
        #expect(database.requests == [
            .query(
                recordType: CommunitySchema.contributionType,
                resultsLimit: CloudKitCommunityTransport.maximumContributions
            ),
            .download(recordNames: ["photos-1", "photos-3"]),
        ])
    }
}
