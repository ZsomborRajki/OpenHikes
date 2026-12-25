//
//  CommunityOriginTests.swift
//  OpenHikesTests
//
//  ``Hike/importedFromListingID`` holds both kinds of identity, so one read
//  the wrong way shows only as a hike that will not open.
//
//  A `CKRecord` built here reaches nothing: nothing here saves it.
//

import CloudKit
import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Community origin and identity")
struct CommunityOriginTests {
    /// One curated route, and the pieces a published one is spelled from.
    private enum Sample {
        /// Seven digits, as OpenStreetMap's relation ids have.
        static let relationID: Int64 = 1_671_346
        static let submissionID = "submission-42"
        static let authorID = "_abc123"
        static let latitude = 47.63
        static let longitude = 12.86
        static let distanceMeters: Double = 8000
        /// Fixed moments, so that two listings compare equal.
        static let walkedInterval: TimeInterval = 1_750_000_000
        static let editedInterval: TimeInterval = 1_750_100_000
        static let walked = Date(timeIntervalSince1970: walkedInterval)
        static let editedAt = Date(timeIntervalSince1970: editedInterval)

        /// `osmc:symbol` in its full form, so that the facts below went
        /// through the real parser.
        static let tags = [
            "name": "Soleleitungsweg",
            "route": "hiking",
            "ref": "411",
            "osmc:symbol": "red:red:white_bar:411:black",
            "roundtrip": "no",
            "from": "Ramsau",
            "to": "Bad Reichenhall",
            "operator": "Alpenverein Berchtesgaden",
        ]

        static let route = [
            RouteCoordinate(latitude: latitude, longitude: longitude),
            RouteCoordinate(latitude: latitude + 0.01, longitude: longitude + 0.01),
            RouteCoordinate(latitude: latitude + 0.02, longitude: longitude + 0.015),
        ]

        static let trail = CuratedTrail(
            relationID: relationID,
            name: "Soleleitungsweg",
            tags: tags,
            box: TrailCellBounds(
                south: latitude,
                west: longitude,
                north: latitude + 0.02,
                east: longitude + 0.015
            ),
            route: route
        )

        static var facts: CuratedTrailFacts { trail.facts }
    }

    private static func record(recordName: String) -> CKRecord {
        let record = CKRecord(
            recordType: CommunitySchema.listingType,
            recordID: CKRecord.ID(recordName: recordName)
        )
        record[CommunitySchema.Listing.submission] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: Sample.submissionID),
            action: .none
        )
        record[CommunitySchema.Listing.title] = "Thumsee Loop"
        record[CommunitySchema.Listing.authorName] = "Anna Kovacs"
        record[CommunitySchema.Listing.authorID] = Sample.authorID
        record[CommunitySchema.Listing.location] = CLLocation(
            latitude: Sample.latitude,
            longitude: Sample.longitude
        )
        return record
    }

    // MARK: - What each source can and cannot answer

    @Test("a published hike carries an author and a submission, and no relation")
    func publishedOriginCarriesWhatAHikerGave() {
        let origin = CommunityOrigin.published(
            submissionID: Sample.submissionID,
            authorID: Sample.authorID
        )

        #expect(origin.blockableAuthorID == Sample.authorID)
        #expect(origin.submissionID == Sample.submissionID)
        #expect(origin.relationID == nil)
        #expect(origin.curatedFacts == nil)
        #expect(!origin.isCurated)
    }

    @Test("a curated route carries a relation and its facts, and nobody to block")
    func curatedOriginCarriesNoAuthor() {
        let origin = CommunityOrigin.openStreetMap(
            relationID: Sample.relationID,
            facts: Sample.facts
        )

        #expect(origin.blockableAuthorID == nil)
        #expect(origin.submissionID == nil)
        #expect(origin.relationID == Sample.relationID)
        #expect(origin.curatedFacts == Sample.facts)
        #expect(origin.isCurated)
    }

    // MARK: - The one column that holds both

    @Test("a curated identity round-trips through the relation it names")
    func curatedIdentityRoundTrips() {
        let id = CommunityIdentity.curated(relationID: Sample.relationID)

        #expect(id.hasPrefix(CommunityIdentity.curatedPrefix))
        #expect(CommunityIdentity.relationID(of: id) == Sample.relationID)
        #expect(CommunityIdentity.isCurated(id))
    }

    /// A name CloudKit made, because that is the claim: its names are UUIDs,
    /// with neither a colon nor a slash.
    @Test("a CloudKit record name names no relation")
    func recordNamesAreNotCurated() {
        let minted = CKRecord(recordType: CommunitySchema.listingType).recordID.recordName

        #expect(!CommunityIdentity.isCurated(minted))
        #expect(CommunityIdentity.relationID(of: minted) == nil)
        #expect(!CommunityIdentity.isCurated(UUID().uuidString))
        #expect(!CommunityIdentity.isCurated("listing-42"))
    }

    /// An id typed by hand in the Console can look like this. Read as relation
    /// `0`, it would be a real Overpass query.
    @Test("a prefixed id whose tail is not a number names nothing")
    func prefixedNonNumericTailIsRefused() {
        let prefix = CommunityIdentity.curatedPrefix

        #expect(CommunityIdentity.relationID(of: prefix) == nil)
        #expect(CommunityIdentity.relationID(of: "\(prefix)Soleleitungsweg") == nil)
        #expect(CommunityIdentity.relationID(of: "\(prefix)1671346x") == nil)
        #expect(!CommunityIdentity.isCurated(prefix))
    }

    // MARK: - The listing a curated route is drawn as

    /// An empty `authorName` is what ``CommunityHikeRow`` drops its "by …" on,
    /// a `nil` `hikeDate` keeps *1 January 1* off the screen, and a zero
    /// `photoCount` draws no camera.
    @Test("a curated listing has no author, no date and no photographs")
    func curatedListingHasNothingAHikerWouldHaveGivenIt() {
        let listing = CommunityListing(curated: Sample.trail, editedAt: Sample.editedAt)

        #expect(listing.authorName.isEmpty)
        #expect(listing.hikeDate == nil)
        #expect(listing.photoCount == 0)
        #expect(listing.blockableAuthorID == nil)
        #expect(listing.submissionID == nil)
    }

    @Test("a curated listing is identified by its relation and dated by its fetch")
    func curatedListingCarriesItsIdentityAndFacts() {
        let listing = CommunityListing(curated: Sample.trail, editedAt: Sample.editedAt)

        #expect(listing.id == CommunityIdentity.curated(relationID: Sample.relationID))
        #expect(listing.id.hasPrefix(CommunityIdentity.curatedPrefix))
        #expect(listing.relationID == Sample.relationID)
        #expect(listing.isCurated)
        #expect(listing.publishedAt == Sample.editedAt)
        #expect(listing.title == Sample.trail.name)
        #expect(listing.distanceMeters == Sample.trail.distanceMeters)
        #expect(listing.curatedFacts?.waymark?.reference == "411")
        #expect(listing.curatedFacts?.waymark?.color == WaymarkColor.red)
        #expect(listing.curatedFacts?.maintainer == "Alpenverein Berchtesgaden")
    }

    @Test("a published record with no distance shows only its author in the row and callout")
    func aMissingDistanceIsNotZero() throws {
        let listing = try #require(CommunityListing(record: Self.record(recordName: "listing-42")))
        let pin = CommunityMapAnnotation(listing: listing)

        #expect(CommunityHikeRow.subtitle(of: listing) == "by Anna Kovacs")
        #expect(CommunityHikeRow.subtitle(of: listing, isSpoken: true) == "by Anna Kovacs")
        #expect(pin.subtitle == "by Anna Kovacs")
        #expect(pin.spokenSubtitle == "by Anna Kovacs")
    }

    /// VoiceOver reads "km" and "mi" as letters.
    @Test("a row's distance is drawn short and spoken in words, in the region's unit", arguments: [
        ("de_DE", "8 km · by Anna · 2 photos", "8 Kilometer, by Anna, 2 photos"),
        ("en_US", "5 mi · by Anna · 2 photos", "5 miles, by Anna, 2 photos"),
    ])
    func theRowSpeaksItsDistanceInWords(identifier: String, drawn: String, spoken: String) {
        let locale = Locale(identifier: identifier)
        #expect(CommunityHikeRow.subtitle(of: .stub(), locale: locale) == drawn)
        #expect(CommunityHikeRow.subtitle(of: .stub(), isSpoken: true, locale: locale) == spoken)
    }

    @Test("a curated callout leads with the distance and speaks its unit in words")
    func theCalloutLeadsWithTheDistance() {
        let listing = CommunityListing(curated: Sample.trail, editedAt: Sample.editedAt)
        let pin = CommunityMapAnnotation(listing: listing)
        let shape = TrailShape.pointToPoint.displayName

        #expect(pin.subtitle == "\(HikeFormat.length(listing.distanceMeters)) · \(shape)")
        #expect(pin.spokenSubtitle == "\(HikeFormat.spokenLength(listing.distanceMeters)), \(shape)")
    }

    /// Many call sites spell a published listing this way, so its two fields
    /// are read back through the origin they were folded into.
    @Test("the longhand initialiser still produces a published origin")
    func compatibilityInitializerStaysPublished() {
        let listing = CommunityListing(
            id: "listing-42",
            submissionID: Sample.submissionID,
            title: "Thumsee Loop",
            authorName: "Anna Kovacs",
            authorID: Sample.authorID,
            hikeDate: Sample.walked,
            distanceMeters: Sample.distanceMeters,
            photoCount: 2,
            latitude: Sample.latitude,
            longitude: Sample.longitude,
            publishedAt: Sample.editedAt
        )

        #expect(listing.submissionID == Sample.submissionID)
        #expect(listing.blockableAuthorID == Sample.authorID)
        #expect(listing.hikeDate == Sample.walked)
        #expect(!listing.isCurated)
        #expect(listing.curatedFacts == nil)
        #expect(listing.relationID == nil)
    }

    // MARK: - The separation where listings enter the app

    /// A record name can be typed by hand in the Console.
    @Test("a record named like a curated route is refused")
    func recordImpersonatingACuratedRouteIsRefused() throws {
        let impersonating = Self.record(
            recordName: CommunityIdentity.curated(relationID: Sample.relationID)
        )

        #expect(CommunityListing(record: impersonating) == nil)

        // The control: the same record under an ordinary name is a listing.
        let ordinary = try #require(CommunityListing(record: Self.record(recordName: "listing-42")))
        #expect(!ordinary.isCurated)
        #expect(ordinary.blockableAuthorID == Sample.authorID)
    }
}
