//
//  CuratedTrailSourceTests+OneRequest.swift
//  OpenHikesTests
//
//  A search of the map above the sheet: one request, and the rows arrive with
//  their lines.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

extension CuratedTrailSourceTests {
    /// The map above a half-height sheet at a five-kilometre view, around the
    /// suite's own centre.
    private enum Valley {
        static let latitude = 47.62
        static let longitude = 12.97
        static let latitudeDelta = 0.044
        static let longitudeDelta = 0.0665
    }

    static var visibleArea: CommunitySearchArea {
        CommunitySearchArea(
            coordinate: CLLocationCoordinate2D(latitude: Valley.latitude, longitude: Valley.longitude),
            radiusMeters: CommunityQueryPolicy.minimumRadiusMeters,
            visibleSpan: CommunitySearchArea.Span(
                latitudeDelta: Valley.latitudeDelta,
                longitudeDelta: Valley.longitudeDelta
            )
        )
    }

    /// A map about forty by thirty kilometers, still on an ordinary page.
    static var county: CommunitySearchArea {
        let latitudeDelta = 0.36
        let longitudeDelta = 0.4
        return CommunitySearchArea(
            coordinate: visibleArea.coordinate,
            radiusMeters: CommunityQueryPolicy.minimumRadiusMeters * 2,
            visibleSpan: CommunitySearchArea.Span(latitudeDelta: latitudeDelta, longitudeDelta: longitudeDelta)
        )
    }

    /// The two day hikes of ``geometryBody`` with their lines, a continental
    /// path that slipped under the member ceiling with its line, and a route
    /// in two pieces that will not join.
    static let areaWithLinesBody = """
    {"elements":[
        {"type":"relation","id":11,"tags":{"name":"Near Loop","route":"hiking","roundtrip":"yes"},
        "bounds":{"minlat":47.620,"minlon":12.970,"maxlat":47.628,"maxlon":12.980},
        "members":[{"type":"way","role":"","geometry":[
            {"lat":47.620,"lon":12.970},{"lat":47.628,"lon":12.980}]}]},
        {"type":"relation","id":22,"tags":{"name":"Far Path","route":"hiking"},
        "bounds":{"minlat":47.700,"minlon":13.050,"maxlat":47.708,"maxlon":13.060},
        "members":[{"type":"way","role":"","geometry":[
            {"lat":47.700,"lon":13.050},{"lat":47.708,"lon":13.060}]}]},
        {"type":"relation","id":33,"tags":{"name":"Continental Way","route":"hiking"},
        "bounds":{"minlat":45.000,"minlon":10.000,"maxlat":49.000,"maxlon":15.000},
        "members":[{"type":"way","role":"","geometry":[
            {"lat":45.000,"lon":10.000},{"lat":49.000,"lon":15.000}]}]},
        {"type":"relation","id":44,"tags":{"name":"Broken Path","route":"hiking"},
        "bounds":{"minlat":47.610,"minlon":12.960,"maxlat":47.630,"maxlon":12.990},
        "members":[
            {"type":"way","role":"","geometry":[{"lat":47.610,"lon":12.960},{"lat":47.615,"lon":12.965}]},
            {"type":"way","role":"","geometry":[{"lat":47.625,"lon":12.985},{"lat":47.630,"lon":12.990}]}]}
    ]}
    """

    @Test("a search of the map above the sheet is one request, and its rows arrive with their lines")
    func aSmallAreaIsOneRequest() async throws {
        let (source, stub) = Self.makeSource([Self.ok(Self.areaWithLinesBody)])

        let listing = try await source.listings(near: Self.visibleArea, limit: 25)

        let bodies = await stub.bodies
        #expect(bodies.count == 1, "the lines came with the list, so there is no second request")
        #expect(bodies.first?.contains("out geom") == true)
        #expect(bodies.first?.contains("count_members()") == true)
        #expect(listing.trails.map(\.relationID) == [11, 22])
        #expect(listing.trails.allSatisfy { $0.route.count > 1 })
        #expect(listing.notice == nil)
    }

    @Test("one request still offers only day hikes")
    func oneRequestKeepsTheDayHikeFilter() async throws {
        let (source, _) = Self.makeSource([Self.ok(Self.areaWithLinesBody)])

        let listed = try await source.listings(near: Self.visibleArea, limit: 25).trails

        #expect(!listed.map(\.relationID).contains(33))
    }

    @Test("a route that cannot be drawn is not offered at all")
    func anUndrawableRouteIsNotOffered() async throws {
        let (source, _) = Self.makeSource([Self.ok(Self.areaWithLinesBody)])

        let listed = try await source.listings(near: Self.visibleArea, limit: 25).trails

        #expect(!listed.map(\.relationID).contains(44))
    }

    /// The cache is what keeps everything after the list off the network: the
    /// map drawing a row's line, and the hiker opening one.
    @Test("opening a route a one-request search drew sends no request")
    func oneRequestLinesAreKept() async throws {
        let (source, stub) = Self.makeSource([Self.ok(Self.areaWithLinesBody)])

        _ = try await Self.search(source, area: Self.visibleArea)
        let trail = try await Self.open(11, from: source)

        #expect(trail?.name == "Near Loop")
        #expect(await stub.requestCount == 1)
    }

    /// Only the page is kept: the rest of the box was measured and thrown away,
    /// and a route nobody was offered must not take a cache slot from one
    /// somebody was.
    @Test("only the routes the page offered are kept")
    func onlyThePageIsKept() async throws {
        let (source, stub) = Self.makeSource([
            Self.ok(Self.areaWithLinesBody),
            Self.ok(Self.geometryBody),
        ])

        let page = try await Self.search(source, area: Self.visibleArea, limit: 1)
        #expect(page.map(\.relationID) == [11])
        _ = try await Self.open(22, from: source)

        #expect(await stub.requestCount == 2, "the second row was not on the page, so its line was not kept")
    }

    @Test("a county-sized map without squares reports unavailable and asks Overpass nothing")
    func aCountyIsSquaresOnly() async {
        let (source, stub) = Self.makeSource([])
        await #expect(throws: CuratedTrailSearchRefusal.widerThanOverpassIsAsked) {
            try await Self.search(source, area: Self.county)
        }
        #expect(await stub.requestCount == 0)
    }
}
