//
//  MergedCommunityTransportTests.swift
//  OpenHikesTests
//
//  Both halves are stubs, because the real ones are a public database and a
//  volunteer-run API. Each records what it was asked: that CloudKit was never
//  asked shows in no return value.
//
//  The fixtures are placed by **meters from the search's center**, because
//  what is asserted is an order.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Synchronization
import Testing

// Only fixtures here; the tests are in the extensions below. Not the caseless
// enum `convenience_type` asks for, because Swift Testing has to make an
// instance of a suite.
// swiftlint:disable convenience_type
@Suite("Merged community transport")
struct MergedCommunityTransportTests {
    static let center = CLLocationCoordinate2D(latitude: 47.6300, longitude: 12.9900)

    /// Half of ``CuratedTrailQuery/maximumOverpassRadiusMeters``, so that no
    /// search here is too wide to ask.
    private static let radiusMeters: Double = 20_000

    /// What every search here asks about unless a case says otherwise: a
    /// circle, with no rectangle of the map's.
    static let area = CommunitySearchArea(coordinate: center, radiusMeters: radiusMeters)

    /// The page both halves are budgeted from:
    /// ``CuratedTrailQuery/geometryBatchLimit`` and ``CommunityBrowser``'s own
    /// page are this number too.
    static let page = 25

    private static let metersPerDegreeLatitude: Double = 111_320

    /// Meters from ``center``, handed to the two halves in turn, so that an
    /// expected array states the interleave outright. Internal for
    /// `MergedCommunityTransportTests+Curated`.
    enum Offset {
        static let nearest: Double = 1000
        static let near: Double = 2000
        static let far: Double = 3000
        static let farthest: Double = 4000
    }

    /// Seven digits, as real relation ids have here.
    enum Relation {
        static let wimbach: Int64 = 4_811_001
        static let almbach: Int64 = 4_811_002
        static let soleleitung: Int64 = 4_811_003
        /// What a bulk fixture counts up from, kept clear of the three above.
        static let base: Int64 = 4_812_000
    }

    /// Only passed on: nothing is written.
    private static let downloads = FileManager.default.temporaryDirectory
}
// swiftlint:enable convenience_type

// MARK: - Fixtures

// Internal for `MergedCommunityTransportTests+Curated`.
extension MergedCommunityTransportTests {
    /// The tags of a well-mapped Alpine route. `name` is absent, so that no
    /// fixture's tags disagree with the name on its row.
    static let waymarkedTags: [String: String] = [
        "route": "hiking",
        "network": "lwn",
        "ref": "411",
        "osmc:symbol": "red:red:white_bar:411:black",
        "from": "Wimbachbrücke",
        "to": "Wimbachgrieshütte",
        "description": "Wimbachbrücke - Wimbachgries - Wimbachgrieshütte",
    ]

    static func tags(named name: String) -> [String: String] {
        var tags = waymarkedTags
        tags["name"] = name
        return tags
    }

    /// A curated route whose pin stands `metersNorth` of ``center``.
    ///
    /// Placed by its **box**, because that is where a curated pin stands
    /// (``TrailCellBounds/centerCoordinate``): placed by its line, every order
    /// asserted here would agree with a rule the app does not follow. The box
    /// is a few hundred meters across, well within a day hike.
    static func trail(
        _ relationID: Int64,
        named name: String,
        metersNorth: Double
    ) -> CuratedTrail {
        let halfSpan = 0.004
        let latitude = center.latitude + metersNorth / metersPerDegreeLatitude
        let box = TrailCellBounds(
            south: latitude - halfSpan,
            west: center.longitude - halfSpan,
            north: latitude + halfSpan,
            east: center.longitude + halfSpan
        )
        return CuratedTrail(
            relationID: relationID,
            name: name,
            tags: tags(named: name),
            box: box,
            // Four points, so that
            // ``CommunityRouteOutline/simplified(_:maximumPoints:)`` leaves
            // the line alone and an outline can be compared by its count.
            route: [
                RouteCoordinate(latitude: box.south, longitude: box.west),
                RouteCoordinate(latitude: latitude, longitude: box.west),
                RouteCoordinate(latitude: box.north, longitude: center.longitude),
                RouteCoordinate(latitude: box.north, longitude: box.east),
            ]
        )
    }

    /// A published listing `metersNorth` of ``center``, on the curated
    /// fixtures' meridian, so that distance is one number.
    static func published(_ id: String, metersNorth: Double) -> CommunityListing {
        .stub(
            id: id,
            submissionID: "submission-\(id)",
            latitude: center.latitude + metersNorth / metersPerDegreeLatitude,
            longitude: center.longitude
        )
    }

    static func detail(of listing: CommunityListing) -> CommunityHikeDetail {
        let step = 0.001
        return CommunityHikeDetail(
            listing: listing,
            route: [
                RouteCoordinate(latitude: center.latitude, longitude: center.longitude),
                RouteCoordinate(latitude: center.latitude + step, longitude: center.longitude),
            ],
            trackDescription: nil,
            photoPins: [],
            photoFileURLs: [],
            photosOnRecord: 0
        )
    }

    /// The composite and both stubs behind it.
    struct Merged {
        let transport: MergedCommunityTransport
        let cloudKit: StubCommunityTransport
        let overpass: StubCuratedTrailSource
    }

    static func merged(
        published rows: [CommunityListing] = [],
        curated trails: [CuratedTrail] = [],
        elevation: any CuratedElevationSourcing = DormantElevationSource()
    ) -> Merged {
        let cloudKit = StubCommunityTransport()
        cloudKit.listingsResult = .success(rows)
        let overpass = StubCuratedTrailSource(trails: trails)
        return Merged(
            // Answers nothing unless a case passes another, as the composite's
            // own default does.
            transport: MergedCommunityTransport(
                published: cloudKit,
                curated: overpass,
                elevation: elevation
            ),
            cloudKit: cloudKit,
            overpass: overpass
        )
    }

    /// One nearby question, with the scope a tap on *Search this area* asks
    /// with. `firstHalf` is handed whichever half lands first: see
    /// `MergedCommunityTransportTests+PublishedFirst`.
    static func answer(
        _ merged: Merged,
        limit: Int = page,
        scope: CommunityNearbyScope = .withCuratedTrails,
        area: CommunitySearchArea = MergedCommunityTransportTests.area,
        firstHalf: @escaping @Sendable ([CommunityListing]) async -> Void = { _ in /* only the whole answer */ }
    ) async throws -> CommunityNearbyAnswer {
        try await merged.transport.listings(
            near: area,
            limit: limit,
            excluding: [],
            scope: scope,
            firstHalf: { await firstHalf($0.listings) }
        )
    }

    static func nearby(_ merged: Merged, limit: Int = page) async throws -> [CommunityListing] {
        try await answer(merged, limit: limit).listings
    }
}

// MARK: - A published hike never loses its place

extension MergedCommunityTransportTests {
    /// The curated routes are nearer than every published hike, so a merge
    /// that ordered before it spent the limit would fail here.
    @Test("a full page of published hikes leaves no room for a curated one")
    func publishedRowsSpendTheWholeLimit() async throws {
        let step = 50.0
        let merged = Self.merged(
            published: (0..<Self.page).map { index in
                Self.published("listing-\(index)", metersNorth: Double(index) * step)
            },
            curated: (0..<Self.page).map { index in
                Self.trail(
                    Relation.base + Int64(index),
                    named: "Weg \(index)",
                    metersNorth: Offset.nearest / Double(Self.page)
                )
            }
        )

        let rows = try await Self.nearby(merged)

        #expect(rows.count == Self.page)
        #expect(
            !rows.contains { CommunityIdentity.isCurated($0.id) },
            "the nearest curated route is still behind the farthest published hike"
        )
    }

    @Test("three published hikes leave the rest of the page to the curated half")
    func curatedRowsTakeOnlyTheRemainder() async throws {
        let publishedCount = 3
        let offered = Self.page + 5
        let merged = Self.merged(
            published: (0..<publishedCount).map { index in
                Self.published("listing-\(index)", metersNorth: Offset.farthest)
            },
            curated: (0..<offered).map { index in
                Self.trail(Relation.base + Int64(index), named: "Weg \(index)", metersNorth: Offset.nearest)
            }
        )

        let rows = try await Self.nearby(merged)

        #expect(rows.count == Self.page)
        #expect(rows.filter(\.isCurated).count == Self.page - publishedCount)
        #expect(rows.filter { !$0.isCurated }.count == publishedCount)
    }

    @Test("a full page of published hikes buys no geometry at all")
    func afullPageSkipsTheGeometryPass() async throws {
        let step = 50.0
        let merged = Self.merged(
            published: (0..<Self.page).map { index in
                Self.published("listing-\(index)", metersNorth: Double(index) * step)
            },
            curated: (0..<Self.page).map { index in
                Self.trail(Relation.base + Int64(index), named: "Weg \(index)", metersNorth: 10)
            }
        )

        _ = try await Self.nearby(merged)

        #expect(
            merged.overpass.recording.areaRequests.count == 1,
            "the cheap pass still runs, beside CloudKit"
        )
        #expect(merged.overpass.recording.completionSizes.isEmpty)
    }

    /// Asserted on the request, because the rows are the same when a whole
    /// page is asked for and cut afterwards.
    @Test("geometry is fetched for the rows that fit, not for the page")
    func geometryIsFetchedOnlyForTheRoomLeft() async throws {
        let publishedCount = 20
        let offered = Self.page + 5
        let merged = Self.merged(
            published: (0..<publishedCount).map { index in
                Self.published("listing-\(index)", metersNorth: Offset.farthest)
            },
            curated: (0..<offered).map { index in
                Self.trail(Relation.base + Int64(index), named: "Weg \(index)", metersNorth: Offset.nearest)
            }
        )

        _ = try await Self.nearby(merged)

        #expect(
            merged.overpass.recording.completionSizes == [Self.page - publishedCount],
            "five rows of room, five lines fetched"
        )
    }

    /// There is no center to sort by, so what comes back is the order the
    /// limit was spent in.
    @Test("a typed search spends its limit on the published half first, in order")
    func titleSearchKeepsPublishedRowsInFront() async throws {
        let limit = 4
        let merged = Self.merged(
            published: [
                Self.published("listing-a", metersNorth: Offset.farthest),
                Self.published("listing-b", metersNorth: Offset.far),
            ],
            curated: [
                Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.nearest),
                Self.trail(Relation.almbach, named: "Almbachweg", metersNorth: Offset.near),
                Self.trail(Relation.soleleitung, named: "Soleleitungsweg", metersNorth: Offset.near),
            ]
        )

        let area = Self.area

        let rows = try await merged.transport.listings(matching: "weg", near: area, limit: limit, excluding: [])

        #expect(
            rows.map(\.id) == [
                "listing-a",
                "listing-b",
                CommunityIdentity.curated(relationID: Relation.wimbach),
                CommunityIdentity.curated(relationID: Relation.almbach),
            ]
        )
        #expect(merged.overpass.recording.titleQueries == ["weg"])
        // CloudKit is handed the area too, and ignores it.
        #expect(merged.overpass.recording.titleAreas == [area])
        #expect(merged.cloudKit.recording.titleAreas == [area])
    }
}

// MARK: - One source failing is not the answer failing

extension MergedCommunityTransportTests {
    @Test("Overpass failing costs the curated rows and nothing else")
    func aCuratedFailureIsNotTheAnswerFailing() async throws {
        let merged = Self.merged(
            published: [Self.published("listing-a", metersNorth: Offset.near)],
            curated: [Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.nearest)]
        )
        merged.overpass.nearbyResult = .failure(.rateLimited(retryAfter: 60))

        let rows = try await Self.nearby(merged)

        #expect(rows.map(\.id) == ["listing-a"])
    }

    @Test("CloudKit failing still answers with the curated rows")
    func aPublishedFailureIsNotTheAnswerFailing() async throws {
        let merged = Self.merged(
            curated: [Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.nearest)]
        )
        merged.cloudKit.listingsResult = .failure(.unreachable)

        let rows = try await Self.nearby(merged)

        #expect(rows.map(\.id) == [CommunityIdentity.curated(relationID: Relation.wimbach)])
    }

    @Test("both halves failing throws, and reports CloudKit's failure")
    func bothHalvesFailingReportsThePublishedOne() async {
        let merged = Self.merged()
        merged.cloudKit.listingsResult = .failure(.unreachable)
        merged.overpass.nearbyResult = .failure(.rateLimited(retryAfter: 60))

        await #expect(throws: CommunityFailure.unreachable) {
            try await Self.nearby(merged)
        }
    }

    @Test("a cancelled published half with nothing beside it throws a cancellation, not an outage")
    func aCancelledPublishedHalfStaysACancellation() async {
        let merged = Self.merged()
        merged.cloudKit.listingsCancelled = true

        await #expect(throws: CancellationError.self) {
            try await Self.nearby(merged)
        }
        await #expect(throws: CancellationError.self) {
            try await merged.transport.listings(matching: "Wimbach", near: nil, limit: Self.page, excluding: [])
        }
    }

    @Test("nothing near there is an answer rather than a failure")
    func twoEmptyHalvesDoNotThrow() async throws {
        let rows = try await Self.nearby(Self.merged())

        #expect(rows.isEmpty)
    }

    @Test("both halves are asked about the same area")
    func bothHalvesAreAskedTheSameQuestion() async throws {
        let merged = Self.merged()

        _ = try await Self.nearby(merged)

        let asked = try #require(merged.overpass.recording.areaRequests.first)
        #expect(asked.area.latitude == Self.center.latitude)
        #expect(asked.area.longitude == Self.center.longitude)
        #expect(asked.area.radiusMeters == Self.radiusMeters)
        #expect(asked.limit == Self.page)
        #expect(merged.cloudKit.recording.nearbyRequests.count == 1)
    }
}

// MARK: - Nearest first across both halves

extension MergedCommunityTransportTests {
    /// Each source sorts its own rows. The interleave is the merge's.
    @Test("the merged list is nearest first across both halves")
    func theTwoHalvesInterleaveByDistance() async throws {
        let merged = Self.merged(
            published: [
                Self.published("nearest-published", metersNorth: Offset.nearest),
                Self.published("far-published", metersNorth: Offset.far),
            ],
            curated: [
                Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.near),
                Self.trail(Relation.almbach, named: "Almbachweg", metersNorth: Offset.farthest),
            ]
        )

        let rows = try await Self.nearby(merged)

        #expect(
            rows.map(\.id) == [
                "nearest-published",
                CommunityIdentity.curated(relationID: Relation.wimbach),
                "far-published",
                CommunityIdentity.curated(relationID: Relation.almbach),
            ]
        )
    }
}

// MARK: - A curated id must never reach CloudKit

extension MergedCommunityTransportTests {
    /// That CloudKit was not asked is the assertion: a request that failed
    /// would look the same.
    @Test("opening a curated route never asks CloudKit about it")
    func curatedDetailNeverReachesCloudKit() async throws {
        let trail = Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.nearest)
        let merged = Self.merged(curated: [trail])
        let listing = CommunityListing(curated: trail, editedAt: .now)

        let detail = try await merged.transport.detail(for: listing, downloadingInto: Self.downloads)

        #expect(merged.cloudKit.recording.detailRequests.isEmpty)
        #expect(merged.overpass.recording.trailRequests == [Relation.wimbach])
        #expect(detail.listing.id == listing.id)
        #expect(detail.route.count == trail.route.count)
        #expect(detail.trackDescription == Self.waymarkedTags["description"])
        #expect(detail.photoFileURLs.isEmpty)
        #expect(detail.photosOnRecord == 0)
    }

    @Test("opening a published hike never asks Overpass about it")
    func publishedDetailNeverReachesOverpass() async throws {
        let listing = Self.published("listing-a", metersNorth: Offset.nearest)
        let merged = Self.merged(published: [listing])
        merged.cloudKit.detailResult = .success(Self.detail(of: listing))

        _ = try await merged.transport.detail(for: listing, downloadingInto: Self.downloads)

        #expect(merged.cloudKit.recording.detailRequests == ["listing-a"])
        #expect(merged.overpass.recording.trailRequests.isEmpty)
    }

    @Test("a curated route OSM no longer has is gone rather than empty")
    func aMissingRelationIsNoLongerAvailable() async {
        let trail = Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.nearest)
        // Seeded with nothing, so the source knows no relation at all.
        let merged = Self.merged()
        let listing = CommunityListing(curated: trail, editedAt: .now)

        await #expect(throws: CommunityFailure.noLongerAvailable) {
            try await merged.transport.detail(for: listing, downloadingInto: Self.downloads)
        }
        #expect(merged.cloudKit.recording.detailRequests.isEmpty)
    }

    /// The refusal and the silence together: a throw that had already sent the
    /// delete would look the same to the caller.
    @Test("a curated route cannot be taken down, and no delete is attempted")
    func takingDownACuratedRouteIsRefused() async {
        let trail = Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.nearest)
        let merged = Self.merged(curated: [trail])
        let listing = CommunityListing(curated: trail, editedAt: .now)

        await #expect(throws: CommunityFailure.notPermitted) {
            try await merged.transport.takeDown(.route, published: listing.id, submissionID: "submission-1")
        }
        #expect(merged.cloudKit.recording.takenDown.isEmpty)
    }

    /// Only a hike can be a curated route, however a record typed by hand is
    /// named.
    @Test("what was published is still taken down", arguments: [
        (CommunityUploadKind.route, "record-a"), (.photos, "record-a"),
        (.photos, CommunityIdentity.curated(relationID: 1)),
    ])
    func takingDownAPublicationForwards(kind: CommunityUploadKind, name: String) async throws {
        let merged = Self.merged()

        let outcome = try await merged.transport.takeDown(kind, published: name, submissionID: "submission-1")

        #expect(outcome == .complete)
        #expect(merged.cloudKit.recording.takenDown == [
            .init(kind: kind, publishedID: name, submissionID: "submission-1"),
        ])
    }
}

// MARK: - Everything only a published hike has

extension MergedCommunityTransportTests {
    @Test("the reviewer's methods forward unchanged, and ask Overpass nothing")
    func reviewerMethodsForward() async throws {
        let merged = Self.merged()
        let pending = CommunityPendingSubmission.stub()
        merged.cloudKit.pendingResult = .success(.hikes([pending]))
        merged.cloudKit.detailResult = .success(
            Self.detail(of: Self.published("listing-a", metersNorth: Offset.nearest))
        )

        let queue = try await merged.transport.reviewQueue()
        _ = try await merged.transport.detail(ofPending: pending, downloadingInto: Self.downloads)
        try await merged.transport.publish(pending)
        let photos = CommunityPendingPhotos.stub()
        try await merged.transport.publishPhotos(photos)
        let uploads = [(CommunityUploadKind.route, pending.submissionID), (.photos, photos.photoSubmissionID)]
        for (kind, name) in uploads {
            try await merged.transport.keepOnlyPhotos([], of: kind, submissionID: name, staging: Self.downloads)
            try await merged.transport.decline(kind, submissionID: name)
        }

        #expect(queue.hikes == [pending])
        #expect(merged.cloudKit.recording.queueRequests == 1)
        #expect(merged.cloudKit.recording.pendingDetailRequests == [pending.submissionID])
        #expect(merged.cloudKit.recording.photoEdits.map(\.kind) == [.route, .photos])
        #expect(merged.cloudKit.recording.photoEdits.map(\.submissionID) == ["submission-1", "photo-submission-1"])
        #expect(merged.cloudKit.recording.published == [pending])
        #expect(merged.cloudKit.recording.publishedPhotos == [photos])
        #expect(merged.cloudKit.recording.declined == [.route: ["submission-1"], .photos: ["photo-submission-1"]])
        #expect(merged.overpass.recording.isQuiet)
    }

    @Test(
        "sharing a hike, queueing it and checking on it are CloudKit's alone",
        arguments: [CommunityUploadKind.route, .photos]
    )
    func submissionMethodsForward(kind: CommunityUploadKind) async throws {
        let merged = Self.merged()
        let draft = SeededCommunityFixture.draft()

        let submissionID = try await merged.transport.submit(draft)
        try await merged.transport.queueForReview(kind, submissionID: "submission-2")
        let publication = try await merged.transport.publishedRecord(of: kind, submissionID: submissionID)

        #expect(merged.cloudKit.recording.submissions.map(\.title) == [draft.title])
        #expect(merged.cloudKit.recording.queueAttempts[kind]?.last == "submission-2")
        #expect(merged.cloudKit.recording.publicationChecks == [kind: [submissionID]])
        #expect(publication == nil, "nothing is published until a reviewer publishes it")
        #expect(merged.overpass.recording.isQuiet)
    }
}
