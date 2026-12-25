//
//  CuratedTrailSourceTests+Names.swift
//  OpenHikesTests
//
//  A name typed in the map's search field, answered from the pre-built
//  squares around the map: found without anybody having searched the area,
//  opened without asking again, and never put to Overpass.
//
//  Asserted on requests, like the rest of the suite, because what matters is
//  the request that is not made: a version that asked Overpass for the name's
//  line would draw the same row, at the cost of a slot on a volunteer-run API
//  at every pause in the typing.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

// The coordinates of three routes and two places on the map, which have no
// better names than their own digits.
// swiftlint:disable no_magic_numbers

extension CuratedTrailSourceTests {
    /// The routes the squares hold, in the valley and in another range.
    private enum Named {
        /// The trail the feature was asked for by, in the valley's western
        /// square.
        static let sisakvirag = TrailCellFixture.relation(
            4_115_849,
            name: "Sisakvirág tanösvény (Nagykovácsi, Homok-hegy alja – Nagy-Kopasz)",
            from: TrailCellFixture.point(47.625, 12.975),
            to: TrailCellFixture.point(47.63, 12.985)
        )
        /// A loop in the valley, which an area search there offers.
        static let nearLoop = TrailCellFixture.relation(
            11,
            name: "Near Loop",
            from: TrailCellFixture.point(47.62, 12.97),
            to: TrailCellFixture.point(47.628, 12.98)
        )
        /// A loop in another range, two hundred kilometres away.
        static let ridgeLoop = TrailCellFixture.relation(
            99,
            name: "Ridge Loop",
            from: TrailCellFixture.point(46.5, 11.5),
            to: TrailCellFixture.point(46.505, 11.51)
        )

        static let valleyCenter = CLLocationCoordinate2D(latitude: 47.62, longitude: 12.97)
        static let rangeCenter = CLLocationCoordinate2D(latitude: 46.5, longitude: 11.5)

        /// Where a typed name is looked for over each, at a city's zoom.
        static func around(_ center: CLLocationCoordinate2D) -> CommunitySearchArea {
            CommunitySearchArea(
                coordinate: center,
                radiusMeters: CommunityQueryPolicy.titleSearchRadiusMeters.lowerBound
            )
        }

        static var database: StubTrailCellDatabase {
            StubTrailCellDatabase(cells: [
                TrailCellFixture.name(at: 47.62, 12.97): TrailCellFixture.found([nearLoop, sisakvirag]),
                TrailCellFixture.name(at: 46.5, 11.5): TrailCellFixture.found([ridgeLoop]),
            ])
        }
    }

    /// A source whose squares are `database`, keeping nothing on disk, so
    /// every square read is a request a case can count.
    private static func makeNamedSource(
        _ database: StubTrailCellDatabase
    ) -> (CuratedTrailSource, CuratedTransportStub) {
        makeSource([], cells: TrailCellLibrary(server: database, directory: nil))
    }

    @Test("a name typed over the map is found in its squares unsearched, and opens asking nothing more")
    func aNameAroundTheMap() async throws {
        let database = Named.database
        let (source, overpass) = Self.makeNamedSource(database)

        let found = await source.trails(
            matching: "sisakvirag",
            near: Named.around(Named.valleyCenter),
            limit: 5
        ).trails
        let opened = try await source.trail(of: Named.sisakvirag.id)

        #expect(found.map(\.relationID) == [Named.sisakvirag.id])
        #expect(found.first.map { $0.route.count > 1 } == true, "a match comes with its line")
        #expect(opened?.name == Named.sisakvirag.tags["name"])
        #expect(database.requests.count == 1, "one request for the squares, and none to open the match")
        #expect(await overpass.requestCount == 0)
    }

    /// The squares' matches are about the map on screen; what the last area
    /// search offered may be about somewhere the hiker has since left.
    @Test("the squares' matches lead, and what the last area search offered elsewhere follows")
    func theSquaresLead() async throws {
        let database = Named.database
        let (source, overpass) = Self.makeNamedSource(database)
        _ = try await Self.search(source, area: Named.around(Named.valleyCenter))

        let found = await source.trails(
            matching: "loop",
            near: Named.around(Named.rangeCenter),
            limit: 5
        ).trails

        #expect(found.map(\.relationID) == [Named.ridgeLoop.id, Named.nearLoop.id])
        #expect(await overpass.requestCount == 0)
    }

    /// The field asks the same text again only when the answer says it
    /// missed something; see `CommunityTitleSearchAreaTests`.
    @Test("a square that could not be read is said beside the matches, and reading it later finds them")
    func aMissedSquare() async {
        let valleySquare = TrailCellFixture.name(at: 47.62, 12.97)
        let database = StubTrailCellDatabase(cells: [valleySquare: .failed])
        let (source, overpass) = Self.makeNamedSource(database)

        let missed = await source.trails(matching: "sisakvirag", near: Named.around(Named.valleyCenter), limit: 5)
        database.hold(TrailCellFixture.found([Named.sisakvirag]), as: valleySquare)
        let found = await source.trails(matching: "sisakvirag", near: Named.around(Named.valleyCenter), limit: 5)

        #expect(missed.trails.isEmpty)
        #expect(missed.notice == .incomplete(.unavailable))
        #expect(found.trails.map(\.relationID) == [Named.sisakvirag.id])
        #expect(found.notice == nil)
        #expect(await overpass.requestCount == 0)
    }

    @Test("with no map to look around, a name is matched against what was offered, and no square is asked for")
    func noMapNoSquares() async {
        let database = Named.database
        let (source, overpass) = Self.makeNamedSource(database)

        let found = await source.trails(matching: "sisakvirag", near: nil, limit: 5).trails

        #expect(found.isEmpty)
        #expect(database.requests.isEmpty)
        #expect(await overpass.requestCount == 0)
    }
}

// swiftlint:enable no_magic_numbers
