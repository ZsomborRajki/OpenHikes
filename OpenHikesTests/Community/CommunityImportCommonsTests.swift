//
//  CommunityImportCommonsTests.swift
//  OpenHikesTests
//
//  What a saved curated route holds of the Wikimedia Commons photographs its
//  preview showed — and what it will never offer to send anywhere.
//
//  ## The rule these were written for
//
//  A hiker opens an OpenStreetMap trail, sees Commons photographs pinned along
//  it, saves it, walks it, adds pictures of their own, and offers those to the
//  trail. The form must offer *their* pictures and none of the Commons ones:
//  those are somebody else's work, which the licence lets this hiker keep and
//  look at — credited — and not publish under their name. The listing stamp
//  keeps them out the way it keeps a stranger's community photographs out, and
//  ``HikePhoto/license`` keeps them out on its own.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community import of Commons photos")
struct CommunityImportCommonsTests {
    private static let takenOn = Date(timeIntervalSince1970: 1_600_000_000)

    /// The import refused a trail every case here expects it to keep.
    private struct NotImported: Error {}

    /// A directory of real image files: the import detects the format from the
    /// bytes, so filler would not get in.
    private struct Staging {
        let directory: URL

        init() throws { directory = try Scratch.folder() }

        func file(_ name: String, written: Bool = true) -> URL {
            let url = directory.appendingPathComponent("\(name).jpeg", isDirectory: false)
            if written { try? SamplePhoto.png.write(to: url) }
            return url
        }
    }

    private static func license(_ name: String) -> HikePhotoLicense? {
        URL(string: "https://commons.wikimedia.org/wiki/File:\(name).jpg").map { source in
            HikePhotoLicense(
                name: "CC BY-SA 4.0",
                url: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/"),
                sourceURL: source
            )
        }
    }

    private static func photo(_ url: URL, author: String?, step: Int) throws -> CommonsPhoto {
        let point = Fixture.ridgeRoute[step]
        return CommonsPhoto(
            pin: CommunityPhotoPin(capturedAt: takenOn, coordinate: point.clCoordinate),
            fileURL: url,
            credit: CommonsPhotoCredit(
                author: author,
                license: try #require(license(url.deletingPathExtension().lastPathComponent))
            )
        )
    }

    private static func curatedListing() -> CommunityListing {
        CommunityListing(
            id: CommunityIdentity.curated(relationID: 4242),
            origin: .openStreetMap(
                relationID: 4242,
                facts: CuratedTrailFacts(tags: ["name": "Soleleitensteig"], route: [])
            ),
            title: "Soleleitensteig",
            authorName: "",
            hikeDate: nil,
            distanceMeters: 1100,
            photoCount: 0,
            latitude: 37.33,
            longitude: -122.03,
            publishedAt: takenOn
        )
    }

    private static func detail(_ commons: [CommonsPhoto]) -> CommunityHikeDetail {
        var detail = CommunityHikeDetail(
            listing: curatedListing(),
            route: Fixture.ridgeRoute,
            trackDescription: nil,
            photoPins: [],
            photoFileURLs: [],
            photosOnRecord: 0
        )
        detail.commonsPhotos = commons
        return detail
    }

    private func imported(
        _ detail: CommunityHikeDetail,
        in sandbox: PhotoStoreSandbox
    ) async throws -> (Hike, CommunityPhotoCopy) {
        let outcome = await CommunityImport.importHike(
            detail,
            into: try Fixture.modelContext(),
            store: sandbox.store
        )
        guard case let .imported(hike, photos) = outcome else { throw NotImported() }
        return (hike, photos)
    }

    // MARK: - What the saved hike holds

    /// Nobody asked Commons about this hike, and deleting every photograph that
    /// came with it must not read as a hike that is owed the question.
    @Test("a saved curated route whose Commons photographs are deleted is not given them again")
    func deletedPhotographsStayDeleted() async throws {
        let staging = try Staging()
        let sandbox = PhotoStoreSandbox()
        let (hike, _) = try await imported(
            Self.detail([
                try Self.photo(staging.file("summit"), author: "Anna", step: 2),
                try Self.photo(staging.file("lake"), author: nil, step: 4),
            ]),
            in: sandbox
        )
        try #require(hike.photos.count == 2)

        for photo in hike.photos {
            HikePhotoImport.remove(photo, from: hike, store: sandbox.store)
        }

        #expect(hike.photos.isEmpty)
        #expect(!HikeCommonsPhotos.isOwed(hike, along: hike.route))
    }

    @Test("a saved curated route holds the Commons photographs its preview showed, credited")
    func commonsPhotographsAreSavedWithTheirCredit() async throws {
        let staging = try Staging()
        let (hike, copy) = try await imported(
            Self.detail([
                try Self.photo(staging.file("summit"), author: "Anna", step: 2),
                try Self.photo(staging.file("lake"), author: nil, step: 4),
            ]),
            in: PhotoStoreSandbox()
        )

        #expect(copy.isComplete)
        #expect(hike.photos.count == 2)
        let sources = Set(hike.photos.compactMap(\.license?.sourceURL.lastPathComponent))
        #expect(sources == ["File:summit.jpg", "File:lake.jpg"])
        #expect(hike.photos.compactMap(\.importedAuthorName) == ["Anna"], "a file page naming nobody names nobody")
        #expect(hike.photos.allSatisfy { $0.matchEvidence == .place }, "pinned by the camera's own position")
    }

    @Test("each copy stands where its pin stood, on the route")
    func copiesKeepTheirPins() async throws {
        let staging = try Staging()
        let (hike, _) = try await imported(
            Self.detail([try Self.photo(staging.file("summit"), author: "Anna", step: 3)]),
            in: PhotoStoreSandbox()
        )

        let coordinate = try #require(hike.photos.first?.coordinate)
        #expect(coordinate.latitude == Fixture.ridgeRoute[3].latitude)
        #expect(coordinate.longitude == Fixture.ridgeRoute[3].longitude)
    }

    // MARK: - What it will never send

    /// The user's rule, end to end: Commons copies in, the hiker's own picture
    /// added afterwards, and the publishing gate offering exactly the second.
    @Test("only the photographs the hiker adds afterwards are offered for publishing")
    func onlyOwnPhotographsArePublishable() async throws {
        let staging = try Staging()
        let (hike, _) = try await imported(
            Self.detail([try Self.photo(staging.file("summit"), author: "Anna", step: 2)]),
            in: PhotoStoreSandbox()
        )
        let own = HikePhoto(capturedAt: Self.takenOn, coordinate: Fixture.ridgeRoute[5].clCoordinate)
        hike.addPhoto(own)

        #expect(hike.photos.count == 2)
        #expect(CommunityPublisher.ownPhotos(of: hike).map(\.id) == [own.id])
        #expect(CommunityPublisher.shareablePhotos(of: hike).map(\.id) == [own.id])
    }

    /// The licence keeps a copy out on its own, whatever the listing stamp
    /// says — so a Commons photograph that ever reaches a hike some other way
    /// is still not the hiker's to send.
    @Test("a photograph under somebody else's licence is never the hiker's own")
    func licenseAloneKeepsItOut() throws {
        let license = try #require(Self.license("anywhere"))
        #expect(!HikePhoto(license: license).isOwn)
    }

    // MARK: - What a failed copy offers

    @Test("a Commons photograph that did not copy is offered again, and lands on the retry")
    func failedCopyIsRetried() async throws {
        let staging = try Staging()
        let missing = staging.file("lake", written: false)
        let detail = Self.detail([
            try Self.photo(staging.file("summit"), author: "Anna", step: 2),
            try Self.photo(missing, author: "Bence", step: 4),
        ])
        let sandbox = PhotoStoreSandbox()
        let (hike, first) = try await imported(detail, in: sandbox)
        #expect(first.failed.count == 1)

        try SamplePhoto.png.write(to: missing)
        let retried = await CommunityImport.copyPhotos(
            of: detail,
            onto: hike,
            after: first,
            store: sandbox.store
        )

        #expect(retried.isComplete)
        #expect(hike.photos.count == 2, "the one that landed the first time is not copied twice")
    }

    // MARK: - Beside the other sets

    private static let hut = TrailPlace(
        latitude: 47.61,
        longitude: 12.98,
        name: "Kärlingerhaus",
        symbol: .shelter,
        note: ""
    )

    /// A preview holding the author's photographs, a contributed set and
    /// Commons', two of each. Every pin claims the author's hut, and is taken
    /// a minute after the one before it.
    private static func mixedDetail(own: [URL], contributed: [URL], commons: [URL]) throws -> CommunityHikeDetail {
        func pin(_ minute: Int) -> CommunityPhotoPin {
            CommunityPhotoPin(
                capturedAt: takenOn.addingTimeInterval(Double(minute) * 60),
                coordinate: Fixture.ridgeRoute[minute].clCoordinate,
                placeID: hut.id
            )
        }
        var detail = CommunityHikeDetail(
            listing: .stub(),
            route: Fixture.ridgeRoute,
            places: [hut],
            trackDescription: nil,
            photoPins: [pin(0), pin(1)],
            photoFileURLs: own,
            photosOnRecord: own.count,
            contributions: [
                CommunityPhotoContribution(
                    id: "c1",
                    photoSubmissionID: "c1-submission",
                    authorName: "Bence",
                    authorID: "c1-author",
                    publishedAt: takenOn,
                    photoPins: [pin(2), pin(3)],
                    photoFileURLs: contributed,
                    photosOnRecord: contributed.count
                ),
            ]
        )
        detail.commonsPhotos = try zip(commons, ["Cili", "Dora"]).enumerated().map { index, photo in
            var license = try #require(license(photo.1))
            license.fileSHA1 = "sha1-\(photo.1)"
            return CommonsPhoto(
                pin: pin(4 + index),
                fileURL: photo.0,
                credit: CommonsPhotoCredit(author: photo.1, license: license)
            )
        }
        return detail
    }

    /// Every photograph of ``mixedDetail(own:contributed:commons:)`` on
    /// `hike`, stamped as its own set is and as no other.
    private static func expectOwnStamps(on hike: Hike) throws {
        let photos = hike.photos.sorted { $0.capturedAt < $1.capturedAt }
        try #require(photos.count == 6)
        let place = try #require(hike.places.first).id
        #expect(photos.map(\.importedAuthorName) == [nil, nil, "Bence", "Bence", "Cili", "Dora"])
        #expect(photos.map(\.placeID) == [place, place, nil, nil, nil, nil])
        #expect(photos.map(\.matchEvidence) == [nil, nil, nil, nil, .place, .place])
        #expect(photos.map(\.license?.sourceURL.lastPathComponent) == [
            nil, nil, nil, nil, "File:Cili.jpg", "File:Dora.jpg",
        ])
        #expect(photos.map(\.license?.fileSHA1) == [nil, nil, nil, nil, "sha1-Cili", "sha1-Dora"])
        #expect(photos.allSatisfy { $0.importedFromListingID == hike.importedFromListingID && !$0.isOwn })
    }

    @Test("a preview with every kind of photograph gives each copy its own set's stamp, in the strip's order")
    func everySetKeepsItsOwnStamp() async throws {
        let staging = try Staging()
        let detail = try Self.mixedDetail(
            own: [staging.file("own-0"), staging.file("own-1")],
            contributed: [staging.file("c1-0"), staging.file("c1-1")],
            commons: [staging.file("commons-0"), staging.file("commons-1")]
        )
        let (hike, copy) = try await imported(detail, in: PhotoStoreSandbox())

        #expect(copy.isComplete)
        #expect(hike.photos.map(\.capturedAt) == hike.photos.map(\.capturedAt).sorted())
        try Self.expectOwnStamps(on: hike)
    }

    @Test("a photograph of each set that lands on the retry is stamped as it would have been")
    func everySetKeepsItsOwnStampOnRetry() async throws {
        let staging = try Staging()
        let missing = ["own-1", "c1-1", "commons-1"].map { staging.file($0, written: false) }
        let detail = try Self.mixedDetail(
            own: [staging.file("own-0"), missing[0]],
            contributed: [staging.file("c1-0"), missing[1]],
            commons: [staging.file("commons-0"), missing[2]]
        )
        let sandbox = PhotoStoreSandbox()
        let (hike, first) = try await imported(detail, in: sandbox)
        #expect(first.failed == [
            .init(contributionID: nil, index: 1),
            .init(contributionID: "c1", index: 1),
            .init(contributionID: CommunityPhotoCopy.commonsSet, index: 1),
        ])

        for url in missing { try SamplePhoto.png.write(to: url) }
        let second = await CommunityImport.copyPhotos(
            of: detail,
            onto: hike,
            after: first,
            store: sandbox.store
        )

        #expect(second.isComplete)
        try Self.expectOwnStamps(on: hike)
    }
}
